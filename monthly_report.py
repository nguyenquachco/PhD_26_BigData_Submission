"""monthly_report.py - Tạo báo cáo tháng (chạy monthly_report.hql) và đọc các file CSV kết quả từ HDFS cho streamlit_app.py."""
import re

import hive_utils as hu

# Tên thư mục báo cáo trên HDFS và tiêu đề cột CSV (phải khớp thứ tự cột SELECT trong monthly_report.hql)
REPORTS = {
    "summary": ["khoa", "so_luot_kham", "so_noi_tru_cap_cuu", "tong_chi_phi", "ngay_dieu_tri_tb", "so_tu_vong"],
    "top_diseases": ["hang", "ten_benh", "so_ca"],
    "readmission": ["khoa", "so_luot_ra_vien", "so_tai_nhap", "ty_le_pct"],
    "top_cost_patients": ["khoa", "hang", "ma_benh_nhan", "tong_chi_phi_bn"],
}
REPORT_VIEWS = {"v_top10_benh": "top10_diseases.hql", "v_ty_le_tai_nhap": "readmission_30_days.hql",
                "v_xep_hang_chi_phi": "top_cost_patients.hql"}        # view mà monthly_report.hql cần


def months_with_data(db):
    """Các (năm, tháng) có dữ liệu, lấy từ danh sách phân vùng của bảng nhap_vien."""
    parts = hu.query_df(f"SHOW PARTITIONS {db}.nhap_vien").iloc[:, 0]
    return sorted((int(m.group(1)), int(m.group(2))) for m in (re.match(r"nam=(\d+)/thang=(\d+)", p) for p in parts) if m)


def folder(db, year, month, name):
    return f"{hu.REPORT_DIR}/{db}/{year}-{month}/{name}"


def report_exists(db, year, month):
    client = hu.hdfs()
    return all(client.status(folder(db, year, month, n), strict=False) for n in REPORTS)


def run_month(db, year, month, log=print):
    """Tạo báo cáo của một tháng trên HDFS. Trả về False nếu tháng đó không có dữ liệu."""
    if (year, month) not in months_with_data(db):
        log(f"• Tháng {month:02d}/{year} không có dữ liệu trong {db}, không tạo báo cáo")
        return False
    conn = hu.connect()
    try:
        cur = conn.cursor()
        existing = set(hu.fetch(cur, f"SHOW TABLES IN {db}").iloc[:, 0])
        for view, script in REPORT_VIEWS.items():            # thiếu view thì tạo từ script phân tích (không chạy câu SELECT xem)
            if view not in existing:
                hu.run_script(cur, script, db, wanted=lambda code: not code.startswith("SELECT"))
                log(f"✓ đã tạo view {view}")
        hu.fetch(cur, f"SET hivevar:nam={year}")
        hu.fetch(cur, f"SET hivevar:thang={month}")
        log(f"▶ Tạo báo cáo tháng {month:02d}/{year} của {db} (monthly_report.hql)")
        hu.run_script(cur, "monthly_report.hql", db,
                      after=lambda code: code.startswith("INSERT") and log(f"  ✓ đã ghi báo cáo {code.splitlines()[0].rsplit('/', 1)[-1].strip(chr(39))}"))
    finally:
        conn.close()
    log(f"✔ Báo cáo tháng {month:02d}/{year} đã tạo xong")
    return True


def read_report(db, year, month):
    """Đọc báo cáo đã tạo: {tên file CSV: nội dung (bytes, có BOM và dòng tiêu đề)}."""
    client, files = hu.hdfs(), {}
    for name, header in REPORTS.items():
        data = b""
        for f in sorted(client.list(folder(db, year, month, name))):          # ghép các file part-* (bỏ file ẩn)
            if not f.startswith((".", "_")):
                with client.read(f"{folder(db, year, month, name)}/{f}") as reader:
                    data += reader.read()
        files[f"{db}_{year}-{month:02d}_{name}.csv"] = b"\xef\xbb\xbf" + ",".join(header).encode("utf-8") + b"\n" + data
    return files
