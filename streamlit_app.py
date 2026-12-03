"""streamlit_app.py - Ứng dụng web: xem/xóa cơ sở dữ liệu Hive, nạp một thư mục dữ liệu (chạy các script .hql),
tạo và tải báo cáo tháng, nhật ký thao tác. Chạy bằng ./run.sh"""
import calendar
import io
import json
import os
import re
import threading
import time
import zipfile
from collections import deque
from datetime import datetime
from datetime import time as clock
from zoneinfo import ZoneInfo

import pandas as pd
import streamlit as st

import hive_utils as hu
import monthly_report as mr

TITLE = "BT05 - Phân tích dữ liệu y tế bệnh viện với Hive UDF"
MAX_LOG = 500                                        # chỉ giữ 500 dòng nhật ký mới nhất, dòng cũ tự bị xóa
MAX_FILE_MB = 250                                    # dung lượng tối đa mỗi file được tải lên (generator cắt file <= 200 MB)
MAX_TOTAL = 2 * 1024 ** 3                            # tổng dung lượng tối đa một thư mục (file được giữ trong RAM của server)
SCHEDULE_FILE = os.path.join(hu.ROOT, ".streamlit", "report_schedule.json")     # lịch báo cáo tự động
DAY_MODES = ["Đầu tháng", "Cuối tháng", "Ngày tùy chọn"]
TZ = ZoneInfo("Asia/Ho_Chi_Minh")                   # giờ Việt Nam cho nhật ký và hẹn giờ (container chạy giờ UTC)

st.set_page_config(page_title=TITLE, layout="wide")


def local_now():
    """Giờ hiện tại theo TZ, không kèm thông tin múi giờ (để so sánh trực tiếp với giờ hẹn người dùng nhập)."""
    return datetime.now(TZ).replace(tzinfo=None)


# ============================================================================= lịch báo cáo tự động
def load_schedule():
    try:
        with open(SCHEDULE_FILE, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {"enabled": False, "mode": DAY_MODES[0], "day": 15, "time": "07:00", "db": None, "last_run": None}


def save_schedule(cfg):
    os.makedirs(os.path.dirname(SCHEDULE_FILE), exist_ok=True)
    with open(SCHEDULE_FILE, "w", encoding="utf-8") as f:
        json.dump(cfg, f, ensure_ascii=False, indent=1)


def run_time(cfg, year, month):
    """Thời điểm hẹn giờ của một tháng."""
    last = calendar.monthrange(year, month)[1]
    day = {DAY_MODES[0]: 1, DAY_MODES[1]: last}.get(cfg["mode"], min(int(cfg["day"]), last))
    hour, minute = map(int, cfg["time"].split(":"))
    return datetime(year, month, day, hour, minute)


def next_run(cfg, now):
    year, month = now.year, now.month
    if cfg.get("last_run") == f"{year}-{month:02d}":
        year, month = (year + 1, 1) if month == 12 else (year, month + 1)
    return run_time(cfg, year, month)


def report_month(cfg, now):
    """Tháng được báo cáo: chạy đầu tháng thì báo cáo tháng trước, còn lại báo cáo tháng hiện tại."""
    if cfg["mode"] == DAY_MODES[0]:
        return (now.year - 1, 12) if now.month == 1 else (now.year, now.month - 1)
    return now.year, now.month


# ============================================================================= trạng thái chung của server
def short_error(e):
    """Rút gọn thông báo lỗi dài của Hive."""
    text = str(e)
    m = re.search(r"errorMessage=['\"](.{0,600})", text, re.DOTALL)
    return m.group(1) if m else text[:600]


class AppState:
    """Một bản duy nhất cho cả server: nhật ký, tác vụ đang chạy (mỗi lúc chỉ một tác vụ Hive), bộ hẹn giờ báo cáo."""

    def __init__(self):
        self.logs = deque(maxlen=MAX_LOG)
        self.lock = threading.Lock()
        self.cancel = threading.Event()
        self.job, self.kind = None, None              # tên và loại tác vụ đang chạy
        self.version = 0                              # tăng sau mỗi tác vụ -> trang đọc lại thông tin
        self.select_db = None                         # cơ sở dữ liệu cần chọn sẵn sau khi nạp
        self.download = None                          # (tên file zip, nội dung) vừa chuẩn bị xong

    def log(self, message):
        stamp = local_now().strftime("%H:%M:%S")
        for i, line in enumerate(str(message).splitlines() or [""]):
            self.logs.append(f"[{stamp}] {line}" if i == 0 else f"           {line}")

    def _begin(self, name, kind):
        with self.lock:
            if self.job:
                self.log(f"• Đang bận ({self.job}), chưa thể chạy: {name}")
                return False
            self.job, self.kind = name, kind
            self.cancel.clear()
            return True

    def _run(self, name, work):
        try:
            work()
        except hu.Cancelled:
            self.log(f"⏹ Đã hủy: {name}")
        except Exception as e:
            self.log(f"✗ Lỗi ({name}): {short_error(e)}")
        finally:
            self.job, self.kind = None, None
            self.version += 1

    def start(self, name, work, kind="other"):
        """Chạy tác vụ dài ở luồng nền để giao diện vẫn dùng được."""
        if self._begin(name, kind):
            threading.Thread(target=self._run, args=(name, work), daemon=True).start()

    def run_now(self, name, work):
        """Chạy tác vụ ngắn ngay trong lượt vẽ trang hiện tại."""
        if self._begin(name, "other"):
            self._run(name, work)

    def scheduler(self):
        """Luồng hẹn giờ: cứ 20 giây kiểm tra đã đến giờ tạo báo cáo tự động chưa."""
        while True:
            try:
                cfg, now = load_schedule(), local_now()
                month_key = f"{now.year}-{now.month:02d}"
                if cfg["enabled"] and cfg["db"] and not self.job and cfg["last_run"] != month_key \
                        and now >= run_time(cfg, now.year, now.month):
                    year, month = report_month(cfg, now)
                    save_schedule(dict(cfg, last_run=month_key))
                    self.log(f"⏰ Đến giờ hẹn: tạo báo cáo tự động tháng {month:02d}/{year} của {cfg['db']}")
                    self.start("Báo cáo tự động", lambda: mr.run_month(cfg["db"], year, month, log=self.log), "report")
            except Exception as e:
                self.log(f"✗ Lỗi bộ hẹn giờ: {short_error(e)}")
            time.sleep(20)


@st.cache_resource
def get_state():
    state = AppState()
    threading.Thread(target=state.scheduler, daemon=True).start()
    return state


# ============================================================================= tiện ích giao diện
def number(n):
    return "—" if n is None else f"{n:,}".replace(",", ".")


def file_size(n):
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.1f} {unit}" if unit != "B" else f"{n} B"
        n /= 1024


def database_name(folder):
    """Tên cơ sở dữ liệu mặc định = tên thư mục được chọn (đổi thành tên hợp lệ)."""
    name = re.sub(r"[^a-z0-9_]+", "_", os.path.basename(os.path.normpath(folder)).lower()).strip("_") if folder else ""
    return "db_" + name if name[:1].isdigit() else name


def column_tree(table):
    """Danh sách cột của một bảng, dạng cây thư mục."""
    items = [f"{c} : {t}" for c, t in table["columns"]] + [f"{c} : {t}  [phân vùng]" for c, t in table["partitions"]]
    return f"{table['name']}/\n" + "\n".join(("└── " if i == len(items) - 1 else "├── ") + x for i, x in enumerate(items))


def month_inputs(prefix):
    """Hai ô nhập tháng/năm, mặc định tháng/năm hiện tại theo thời gian thực."""
    today = local_now().date()
    a, b = st.columns(2)
    month = a.number_input("Tháng", 1, 12, today.month, key=f"{prefix}_month")
    year = b.number_input("Năm", 2000, 2100, today.year, key=f"{prefix}_year")
    return int(year), int(month)


# ============================================================================= các hộp thoại
@st.dialog("Xác nhận xóa cơ sở dữ liệu")
def delete_dialog(db):
    st.warning(f"Xóa cơ sở dữ liệu **{db}** (mọi bảng, view, hàm và báo cáo tháng). Không thể hoàn tác. "
               "Dữ liệu CSV thô trên HDFS và trên máy được giữ lại.")
    a, b = st.columns(2)
    if a.button("Xóa", type="primary", width="stretch"):
        with st.spinner("Đang xóa..."):
            state.run_now(f"Xóa {db}", lambda: hu.drop_database(db, state.log))
        st.rerun()
    if b.button("Không xóa", width="stretch"):
        st.rerun()


@st.dialog("Tạo báo cáo tháng")
def report_dialog(db):
    st.write(f"Cơ sở dữ liệu: **{db}**")
    year, month = month_inputs("create")
    if st.button("Tạo báo cáo", type="primary"):
        state.start(f"Báo cáo {month:02d}/{year}", lambda: mr.run_month(db, year, month, log=state.log), "report")
        st.rerun()


@st.dialog("Tải báo cáo tháng")
def download_dialog(db):
    st.write(f"Cơ sở dữ liệu: **{db}**. Nếu báo cáo của tháng chọn chưa có, ứng dụng sẽ tạo trước.")
    year, month = month_inputs("download")
    if st.button("Chuẩn bị tệp ZIP", type="primary"):
        def prepare():
            if not mr.report_exists(db, year, month):
                state.log(f"• Chưa có báo cáo tháng {month:02d}/{year}, tiến hành tạo")
                if not mr.run_month(db, year, month, log=state.log):
                    return
            files = mr.read_report(db, year, month)
            buffer = io.BytesIO()
            with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as z:
                for name, content in files.items():
                    z.writestr(name, content)
                    state.log(f"  ✓ {name} ({content.count(10) - 1} dòng dữ liệu)")
            state.download = (f"bao_cao_{db}_{year}-{month:02d}.zip", buffer.getvalue())
            state.log(f"✔ Đã nén {len(files)} file CSV thành {state.download[0]}, bấm nút lưu để tải về máy")

        state.download = None
        st.session_state["waiting_download"] = True
        state.start(f"Chuẩn bị báo cáo {month:02d}/{year}", prepare, "download")
        st.rerun()


@st.dialog("Báo cáo đã sẵn sàng")
def ready_dialog(name, content):
    st.success(f"{name} ({file_size(len(content))})")
    st.download_button("💾 Lưu tệp ZIP về máy", content, name, "application/zip", type="primary")
    st.caption("Muốn chọn thư mục lưu: bật tùy chọn 'Hỏi vị trí lưu mỗi tệp trước khi tải xuống' trong cài đặt trình duyệt.")


# ============================================================================= trang chính
state = get_state()
ss = st.session_state
ss.setdefault("refresh", 0)
ss["seen"] = (state.version, state.job)                    # mốc để phần nhật ký biết khi nào cần vẽ lại cả trang
busy = state.job is not None

st.title("Ứng dụng phân tích dữ liệu y tế bệnh viện với Hive UDF")
(tab,) = st.tabs(["Dữ liệu"])
with tab:
    # ------------------------------------------------------------------------- 1. thông tin dữ liệu
    st.subheader("Thông tin dữ liệu")
    try:
        databases = hu.list_databases()
    except Exception as e:
        databases = []
        st.error(f"Không kết nối được Hive: {short_error(e)}")
    if state.select_db in databases:
        ss["db"], state.select_db = state.select_db, None
    if databases and ss.get("db") not in databases:
        ss["db"] = next((d for d in databases if d != "default"), databases[0])

    row = st.columns([5, 1, 1], vertical_alignment="bottom")
    db = row[0].selectbox("Cơ sở dữ liệu", databases, key="db")
    if row[1].button("🔄 Làm mới", width="stretch"):
        ss["refresh"] += 1
        state.log(f"• Làm mới thông tin cơ sở dữ liệu {db} từ Hive")
    if row[2].button("🗑️ Xóa", width="stretch", disabled=busy or db in (None, "default")):
        delete_dialog(db)

    if db:
        key = (db, state.version, ss["refresh"])
        if ss.get("info_key") != key:                       # chỉ hỏi lại Hive khi đổi CSDL, bấm làm mới hoặc vừa có tác vụ xong
            try:
                with st.spinner("Đang đọc thông tin từ Hive..."):
                    ss["info"], ss["info_key"] = hu.database_info(db), key
            except Exception as e:
                ss["info"] = []
                st.error(f"Không đọc được thông tin: {short_error(e)}")
        tables = ss.get("info", [])
        if not tables:
            st.info("Dữ liệu rỗng.")
        else:
            st.write(f"📁 **{db}** — {len(tables)} bảng/view")
            with st.container(height=320, border=True):
                for t in tables:
                    with st.expander(f"{t['name']} — {number(t['rows'])} bản ghi, {len(t['columns']) + len(t['partitions'])} cột"):
                        st.code(column_tree(t), language="text")

    # ------------------------------------------------------------------------- 2. nạp dữ liệu mới
    st.divider()
    st.subheader("Nạp dữ liệu mới")
    row = st.columns([2.4, 2.4, 2, 0.8, 0.8], vertical_alignment="bottom")
    with row[0]:                                            # chọn thư mục trên máy người dùng, trình duyệt tải các file lên server
        uploaded = st.file_uploader("📁 Chọn thư mục trên máy của bạn", accept_multiple_files="directory",
                                    type=["csv", "gz"], max_upload_size=MAX_FILE_MB, key="upload") or []
    selection = tuple((u.name, u.size) for u in uploaded)
    if ss.get("selection") != selection:                    # vừa chọn thư mục khác -> điền lại đường dẫn và tên cơ sở dữ liệu
        ss["selection"] = selection
        top = uploaded[0].name.split("/")[0] if uploaded and "/" in uploaded[0].name else ""
        ss["folder"], ss["new_db"] = top, database_name(top)
    row[1].text_input("Thư mục đã chọn", key="folder", disabled=True)
    new_db = row[2].text_input("Tên cơ sở dữ liệu", key="new_db").strip()
    files = hu.scan_upload(uploaded)
    known = hu.known_tables()
    loadable = [f for f in files if f["table"] in known]
    total = sum(f["size"] for f in files)
    name_ok = bool(re.fullmatch(r"[a-z_][a-z0-9_]*", new_db)) and new_db != "default"
    load = row[3].button("Nạp", type="primary", width="stretch", disabled=busy or not loadable or not name_ok or total > MAX_TOTAL)
    stop = row[4].button("Hủy", width="stretch", disabled=state.kind != "load" or state.cancel.is_set())
    if new_db and not name_ok:
        st.warning("Tên cơ sở dữ liệu chỉ gồm chữ thường không dấu, số, dấu gạch dưới (không bắt đầu bằng số, không phải 'default').")
    if total > MAX_TOTAL:
        st.error(f"Thư mục quá lớn ({file_size(total)}), tối đa {file_size(MAX_TOTAL)}. Hãy sinh dữ liệu nhỏ hơn hoặc nén gzip.")
    if load:
        def load_job(selected=files, name=new_db):
            try:
                hu.load_database(selected, name, state.log, state.cancel)
            finally:
                state.select_db = name

        state.log(f"▶ Bắt đầu nạp thư mục {ss['folder']} ({len(loadable)} file, {file_size(total)}) vào cơ sở dữ liệu {new_db}")
        state.start(f"Nạp {new_db}", load_job, "load")
        st.rerun()
    if stop:
        state.cancel.set()
        state.log("⏹ Đã yêu cầu hủy: dừng sau khi xong file hoặc câu lệnh đang chạy")
        st.rerun()

    if files:
        st.caption(f"{len(files)} file CSV ({file_size(total)}), {len(loadable)} file sẽ được nạp.")
        st.dataframe(pd.DataFrame([{"Tên file": f["name"], "Kích thước": file_size(f["size"]),
                                    "Tên bảng": f["table"] if f["table"] in known else f"{f['table'] or '—'} (không nạp)"}
                                   for f in files]), hide_index=True, width="stretch", height=280)
    elif uploaded:
        st.caption("Thư mục đã chọn không có file CSV nào.")
    else:
        st.caption("Chọn thư mục dữ liệu (ví dụ benh_vien_demo, bên trong là các thư mục con tên bảng). File được tải lên ngay khi chọn, "
                   "hãy chờ tải xong rồi bấm Nạp. Trình duyệt chỉ cho biết tên thư mục, không cho biết đường dẫn đầy đủ.")

    # ------------------------------------------------------------------------- 3. báo cáo tháng
    st.divider()
    st.subheader("Báo cáo tháng")
    no_db = db in (None, "default")
    row = st.columns([1.5, 1.5, 4])
    if row[0].button("📄 Tạo báo cáo", width="stretch", disabled=busy or no_db):
        report_dialog(db)
    if row[1].button("⬇️ Tải báo cáo", width="stretch", disabled=busy or no_db):
        download_dialog(db)
    if state.download and not busy:
        row[2].download_button(f"💾 Lưu {state.download[0]}", state.download[1], state.download[0], "application/zip")
        if ss.pop("waiting_download", False):
            ready_dialog(*state.download)

    cfg = load_schedule()
    auto = st.checkbox("Tự động tạo báo cáo hằng tháng", value=cfg["enabled"], disabled=no_db and not cfg["enabled"])
    row = st.columns(3)
    mode = row[0].selectbox("Ngày sinh báo cáo", DAY_MODES, index=DAY_MODES.index(cfg["mode"]), disabled=not auto)
    day = row[1].number_input("Ngày trong tháng", 1, 31, int(cfg["day"]), disabled=not auto or mode != DAY_MODES[2])
    hour, minute = map(int, cfg["time"].split(":"))
    at = row[2].time_input("Giờ chạy", clock(hour, minute), disabled=not auto)
    new_cfg = dict(cfg, enabled=auto, mode=mode, day=int(day), time=at.strftime("%H:%M"))
    if any(new_cfg[k] != cfg[k] for k in ("enabled", "mode", "day", "time")):
        now = local_now()
        new_cfg["db"] = db if auto and not no_db else cfg["db"]
        # nếu giờ hẹn của tháng này đã qua thì bắt đầu từ tháng sau (không chạy ngay khi vừa bật)
        new_cfg["last_run"] = f"{now.year}-{now.month:02d}" if now >= run_time(new_cfg, now.year, now.month) else None
        save_schedule(new_cfg)
        state.log(f"• Hẹn báo cáo tự động cho {new_cfg['db']}: lần tới {next_run(new_cfg, now):%d/%m/%Y %H:%M}" if auto
                  else "• Đã tắt báo cáo tự động")
        cfg = new_cfg
    if cfg["enabled"]:
        st.caption(f"Đang hẹn cho cơ sở dữ liệu **{cfg['db']}**, lần chạy tới: {next_run(cfg, local_now()):%d/%m/%Y %H:%M}. "
                   "Bộ hẹn giờ chỉ hoạt động khi ứng dụng đang chạy. Chạy đầu tháng sẽ báo cáo tháng trước.")

    # ------------------------------------------------------------------------- 4. nhật ký
    st.divider()
    st.subheader("Nhật ký")

    def log_view():
        """Tự làm mới mỗi 2 giây; khi có tác vụ bắt đầu/kết thúc thì vẽ lại cả trang."""
        if ss.get("seen") != (state.version, state.job):
            st.rerun()
        if state.job:
            st.caption(f"⏳ Đang chạy: {state.job}")
        with st.container(height=330, border=True, autoscroll=True):
            st.code("\n".join(list(state.logs)) or "(chưa có thao tác nào)", language="text")

    st.fragment(run_every=2)(log_view)()
