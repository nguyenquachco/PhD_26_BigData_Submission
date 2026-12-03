"""hive_utils.py - Thao tác Hive/HDFS cho streamlit_app.py: xem và xóa cơ sở dữ liệu, chạy script .hql, nạp một thư mục CSV.
Việc tạo bảng, nạp ORC, phân tích và kiểm tra chất lượng nằm trong các script .hql, file này chỉ gọi chúng."""
import os
import re
import subprocess
import threading

import pandas as pd
from hdfs import InsecureClient
from pyhive import hive

HOST, PORT, USER = "hiveserver2", 10000, "hadoop"     # HiveServer2 của cụm
WEBHDFS = "http://master:9870"                        # WebHDFS: đọc/ghi tệp trên HDFS
RAW_DIR = "/data/medical/raw"                         # CSV thô: RAW_DIR/<cơ sở dữ liệu>/<bảng>/
REPORT_DIR = "/data/medical/reports"                  # báo cáo tháng: REPORT_DIR/<cơ sở dữ liệu>/<năm>-<tháng>/
ROOT = os.path.dirname(os.path.abspath(__file__))     # thư mục dự án (chứa các file .hql)

UDF_NAME = "icd_vn"
UDF_CLASS = "IcdVn"                                   # lớp trong udf_java/IcdVn.java
UDF_JAR = os.path.join(ROOT, "udf_java", "icd-udf.jar")
UDF_JAR_HDFS = "/user/hadoop/udf/icd-vn-udf.jar"
LIB_DIR_HDFS = "/user/hadoop/udf/lib"                 # thư viện opencsv mà load_data.hql nạp bằng ADD JAR
CSV_JARS = ["opencsv-5.9.jar", "commons-beanutils-1.9.4.jar", "commons-collections4-4.1.jar",
            "commons-lang3-3.12.0.jar", "commons-text-1.10.0.jar"]

ANALYSIS_SCRIPTS = [("Top 10 bệnh phổ biến theo tháng/quý/năm", "top10_diseases.hql"),
                    ("Thời gian nằm viện trung bình theo khoa và bệnh", "avg_length_of_stay.hql"),
                    ("Tỷ lệ tái nhập viện trong 30 ngày", "readmission_30_days.hql"),
                    ("Xếp hạng bệnh nhân chi phí cao nhất", "top_cost_patients.hql")]
QUALITY_SCRIPTS = [("Tỷ lệ giá trị NULL", "null_rate.hql"), ("Chi phí bất thường", "abnormal_costs.hql")]

_conn = None                      # phiên Hive dùng chung cho giao diện
_lock = threading.Lock()          # mỗi lúc chỉ một luồng dùng phiên chung


class Cancelled(Exception):
    """Người dùng bấm Hủy."""


# ----------------------------------------------------------------------------- kết nối, truy vấn
def connect():
    """Mở một phiên HiveServer2 mới (mỗi tác vụ nạp/báo cáo dùng phiên riêng vì biến hivevar thuộc về phiên)."""
    return hive.Connection(host=HOST, port=PORT, username=USER, database="default", auth="NONE")


def fetch(cur, sql):
    """Chạy một câu lệnh trên cursor, trả về DataFrame nếu câu lệnh có kết quả, ngược lại None."""
    cur.execute(sql)
    if not cur.description:
        return None
    return pd.DataFrame(cur.fetchall(), columns=[d[0].split(".")[-1] for d in cur.description])


def query_df(sql):
    """Truy vấn bằng phiên dùng chung của giao diện (nếu lỗi thì mở phiên mới và thử lại một lần)."""
    global _conn
    with _lock:
        try:
            _conn = _conn or connect()
            return fetch(_conn.cursor(), sql)
        except Exception:
            _conn = None
            _conn = connect()
            return fetch(_conn.cursor(), sql)


def hdfs():
    return InsecureClient(WEBHDFS, user=USER)


def list_databases():
    return sorted(query_df("SHOW DATABASES").iloc[:, 0])


def describe(table, run=query_df):
    """Cấu trúc bảng 'db.bảng': (cột, cột phân vùng, số dòng theo thống kê của Hive hoặc None)."""
    cols, parts, rows, section = [], [], None, "cols"
    for a, b, c in run(f"DESCRIBE FORMATTED {table}").values.tolist():
        a, b = str(a or "").strip(), str(b or "").strip()
        if a.startswith("# Partition"):          # từ đây trở đi là các cột phân vùng
            section = "parts"
        elif a.startswith("# Detailed"):         # từ đây là thông tin chung của bảng
            section = "info"
        elif a == "" and b == "numRows":         # thống kê số dòng (Hive tự ghi khi INSERT)
            rows = int(str(c).strip())
        elif a and not a.startswith("#") and b and section == "cols":
            cols.append((a, b))
        elif a and not a.startswith("#") and b and section == "parts":
            parts.append((a, b))
    return cols, parts, rows


def database_info(db):
    """Danh sách bảng/view của một cơ sở dữ liệu: [{name, rows, columns, partitions}]. rows = None nếu không có thống kê."""
    tables = []
    for name in sorted(query_df(f"SHOW TABLES IN {db}").iloc[:, 0]):
        cols, parts, rows = describe(f"{db}.{name}")
        if name.startswith("stg_"):              # bảng staging (CSV): Hive không cập nhật thống kê nên số dòng không tin được
            rows = None
        tables.append({"name": name, "rows": rows, "columns": cols, "partitions": parts})
    return tables


def drop_database(db, log):
    """Xóa cơ sở dữ liệu (mọi bảng, view, hàm) và các báo cáo tháng của nó trên HDFS. Dữ liệu CSV thô được giữ lại."""
    if db == "default":
        raise ValueError("Không xóa cơ sở dữ liệu default")
    query_df(f"DROP DATABASE IF EXISTS {db} CASCADE")
    log(f"✓ Đã xóa cơ sở dữ liệu {db}")
    client = hdfs()
    if client.status(f"{REPORT_DIR}/{db}", strict=False):
        client.delete(f"{REPORT_DIR}/{db}", recursive=True)
        log(f"✓ Đã xóa báo cáo cũ {REPORT_DIR}/{db}")


# ----------------------------------------------------------------------------- script .hql
def code_of(statement):
    """Phần lệnh của một đoạn (bỏ các dòng chú thích)."""
    return "\n".join(x for x in statement.splitlines() if not x.lstrip().startswith("--")).strip()


def hql_statements(script, db):
    """Đọc file .hql, thay giá trị biến ten_csdl bằng db và tách thành các câu lệnh theo dấu ';'."""
    with open(os.path.join(ROOT, script), encoding="utf-8") as f:
        text = f.read()
    text = re.sub(r"(SET\s+hivevar:ten_csdl\s*=\s*)\w+", rf"\g<1>{db}", text)
    return [s.strip() for s in text.split(";") if code_of(s)]


def run_script(cur, script, db, cancel=None, wanted=lambda code: True, after=None):
    """Chạy lần lượt các câu lệnh của script trên cursor. wanted(code): có chạy câu này không; after(code): gọi sau mỗi câu.
    Trả về kết quả của câu truy vấn cuối cùng (nếu có). Ném Cancelled nếu người dùng hủy giữa chừng."""
    result = None
    for statement in hql_statements(script, db):
        if cancel is not None and cancel.is_set():
            raise Cancelled()
        code = code_of(statement)
        if not wanted(code):
            continue
        out = fetch(cur, statement)
        if out is not None:
            result = out
        if after:
            after(code)
    return result


# ----------------------------------------------------------------------------- chuẩn bị UDF và thư viện
def ensure_udf(cur, db, log):
    """Đăng ký hàm icd_vn trong cơ sở dữ liệu nếu chưa có (đưa jar lên HDFS trước)."""
    if len(fetch(cur, f"SHOW FUNCTIONS LIKE '{db}.{UDF_NAME}'")):
        log(f"• Hàm UDF {db}.{UDF_NAME} đã có sẵn")
        return
    if not os.path.exists(UDF_JAR):
        raise FileNotFoundError(f"Chưa có {UDF_JAR}. Hãy build bằng udf_java/build.sh")
    client = hdfs()
    client.makedirs(os.path.dirname(UDF_JAR_HDFS))
    client.upload(UDF_JAR_HDFS, UDF_JAR, overwrite=True)
    fetch(cur, f"CREATE FUNCTION {db}.{UDF_NAME} AS '{UDF_CLASS}' USING JAR 'hdfs://master:9000{UDF_JAR_HDFS}'")
    log(f"✓ Đã nạp hàm UDF {db}.{UDF_NAME} (jar: {UDF_JAR_HDFS})")


def ensure_csv_jars(log):
    """Các jar opencsv phải có trên HDFS để đọc bảng staging. Nếu thiếu thì chép từ máy hiveserver2."""
    client = hdfs()
    missing = [j for j in CSV_JARS if not client.status(f"{LIB_DIR_HDFS}/{j}", strict=False)]
    if not missing:
        return
    client.makedirs(LIB_DIR_HDFS)
    tmp = os.path.join(ROOT, "udf_java", "out_lib")
    os.makedirs(tmp, exist_ok=True)
    env = dict(os.environ, SSHPASS=os.environ.get("CLUSTER_PASSWORD", "hadoop"))     # mật khẩu mặc định của cụm
    for j in missing:
        subprocess.run(["sshpass", "-e", "scp", "-o", "StrictHostKeyChecking=no", f"{USER}@{HOST}:/opt/hive/lib/{j}", tmp],
                       env=env, check=True, capture_output=True, timeout=120)
        client.upload(f"{LIB_DIR_HDFS}/{j}", os.path.join(tmp, j), overwrite=True)
        log(f"✓ Đã đưa thư viện {j} lên HDFS")


# ----------------------------------------------------------------------------- nạp một thư mục dữ liệu
def known_tables():
    """Các bảng chính được tạo bởi create_tables.hql."""
    return [m for s in hql_statements("create_tables.hql", "x")
            for m in re.findall(r"^CREATE TABLE IF NOT EXISTS (\w+)", code_of(s))]


def scan_upload(uploaded):
    """Các file CSV (.csv, .csv.gz) trong thư mục người dùng chọn trên máy của họ (trình duyệt tải lên).
    Tên mỗi file có dạng '<thư mục đã chọn>/<bảng>/.../<file>'. Tên bảng = thư mục con nằm trực tiếp trong thư mục đã chọn."""
    files = []
    for u in sorted(uploaded, key=lambda x: x.name):
        parts = u.name.replace("\\", "/").split("/")
        if parts[-1].lower().endswith((".csv", ".csv.gz")) and not parts[-1].startswith("."):
            files.append({"data": u, "name": "/".join(parts[1:]) or parts[0], "size": u.size,
                          "table": parts[1] if len(parts) > 2 else None, "target": "_".join(parts[2:])})
    return files


def load_database(selected, db, log, cancel):
    """Toàn bộ quy trình khi bấm Nạp: tạo bảng -> UDF -> đưa CSV lên HDFS -> nạp ORC -> phân tích -> kiểm tra chất lượng
    -> bảng cho dashboard.
    selected: danh sách file do scan_upload() trả về."""
    tables = known_tables()
    files = [f for f in selected if f["table"] in tables]
    if not files:
        raise ValueError("Thư mục không có file CSV nào nằm trong các thư mục con tên bảng: " + ", ".join(tables))
    conn = connect()
    try:
        cur = conn.cursor()
        log(f"▶ Bước 1/7: tạo cơ sở dữ liệu {db} và các bảng (create_tables.hql)")
        before = set()
        if db in set(fetch(cur, "SHOW DATABASES").iloc[:, 0]):
            before = set(fetch(cur, f"SHOW TABLES IN {db}").iloc[:, 0])

        def created(code):
            m = re.match(r"CREATE (?:EXTERNAL )?TABLE IF NOT EXISTS (\w+)", code)
            if m:
                log(f"  {'• đã có sẵn' if m.group(1) in before else '✓ đã tạo'} bảng {db}.{m.group(1)}")

        run_script(cur, "create_tables.hql", db, cancel, after=created)

        log("▶ Bước 2/7: hàm UDF chuyển mã ICD-10 sang tên bệnh tiếng Việt")
        ensure_udf(cur, db, log)
        ensure_csv_jars(log)

        log(f"▶ Bước 3/7: đưa {len(files)} file CSV lên HDFS {RAW_DIR}/{db}")
        client = hdfs()
        for i, f in enumerate(files, 1):
            if cancel.is_set():
                log(f"  đã đưa lên {i - 1}/{len(files)} file")
                raise Cancelled()
            client.makedirs(f"{RAW_DIR}/{db}/{f['table']}")
            f["data"].seek(0)
            client.write(f"{RAW_DIR}/{db}/{f['table']}/{f['target']}", data=f["data"], overwrite=True)
            log(f"  ✓ ({i}/{len(files)}) {f['name']} -> bảng {f['table']}")

        log("▶ Bước 4/7: nạp từ staging sang bảng ORC phân vùng năm/tháng (load_data.hql)")
        with_data = {t for t in tables if client.status(f"{RAW_DIR}/{db}/{t}", strict=False) and client.list(f"{RAW_DIR}/{db}/{t}")}

        def has_source(code):                    # bỏ INSERT của bảng không có file CSV (tránh ghi đè bảng bằng dữ liệu rỗng)
            m = re.match(r"INSERT \w+ TABLE (\w+)", code)
            if m and m.group(1) not in with_data:
                log(f"  • bỏ qua bảng {m.group(1)}: không có file CSV trên HDFS")
                return False
            return True

        done = []

        def loaded(code):
            m = re.match(r"INSERT \w+ TABLE (\w+)", code)
            if m:
                done.append(m.group(1))
                rows = describe(f"{db}.{m.group(1)}", run=lambda s: fetch(cur, s))[2]
                count = f": {rows:,} dòng".replace(",", ".") if rows is not None else ""
                log(f"  ✓ ({len(done)}/{len(with_data)}) đã nạp bảng {m.group(1)}{count}")

        run_script(cur, "load_data.hql", db, cancel, wanted=has_source, after=loaded)

        for title_of_step, group in (("▶ Bước 5/7: các phân tích", ANALYSIS_SCRIPTS),
                                     ("▶ Bước 6/7: kiểm tra chất lượng dữ liệu", QUALITY_SCRIPTS)):
            log(title_of_step)
            for title, script in group:
                log(f"  … {title} ({script})")
                result = run_script(cur, script, db, cancel)
                if result is not None:
                    log(f"  ✓ {title}: {len(result)} dòng kết quả, vài dòng đầu:\n" + result.head(4).to_string(index=False))
        log("▶ Bước 7/7: tạo các bảng cho dashboard Superset (dashboard_tables.hql)")

        def built(code):
            m = re.match(r"CREATE TABLE (\w+)", code)
            if m:
                rows = describe(f"{db}.{m.group(1)}", run=lambda s: fetch(cur, s))[2]
                count = f": {rows:,} dòng".replace(",", ".") if rows is not None else ""
                log(f"  ✓ đã tạo bảng {m.group(1)}{count}")

        run_script(cur, "dashboard_tables.hql", db, cancel, after=built)
        log(f"✔ HOÀN TẤT nạp cơ sở dữ liệu {db}: {len(files)}/{len(files)} file, {len(done)} bảng")
    finally:
        conn.close()
