-- dashboard_tables.hql - Lưu sẵn kết quả phân tích thành bảng ORC cho dashboard Superset (biểu đồ đọc nhanh, không tính lại view)
-- Cần đã nạp dữ liệu và chạy bốn script phân tích. Ứng dụng streamlit_app.py tự chạy script này ở cuối quy trình nạp
SET hivevar:ten_csdl = benh_vien_demo;
USE ${hivevar:ten_csdl};

-- Tổng quan theo tháng và khoa (cho các ô số liệu và biểu đồ lượt khám), tổng chi phí chỉ cộng lượt có chi phí khớp các khoản
-- Cột ky là ngày đầu tháng để Superset dùng làm trục thời gian, ky_thang là chuỗi yyyy-MM để làm trục của heatmap (áp dụng cho các bảng dưới)
DROP TABLE IF EXISTS db_tong_quan;
CREATE TABLE db_tong_quan STORED AS ORC AS
SELECT CAST(CONCAT(nam, '-', LPAD(thang, 2, '0'), '-01') AS DATE) AS ky, CONCAT(nam, '-', LPAD(thang, 2, '0')) AS ky_thang,
       nam, thang, khoa, loai_kham,
       COUNT(*) AS so_luot,
       SUM(IF(tong_chi_phi = tien_kham + tien_giuong + tien_thu_thuat + tien_xet_nghiem + tien_thuoc, tong_chi_phi, 0)) AS tong_chi_phi
FROM nhap_vien
GROUP BY nam, thang, khoa, loai_kham;

-- Top 10 bệnh ở cả bốn mức của ROLLUP (cột loai_ky: thang, quy, nam, toan_ky), ky chỉ có giá trị ở mức tháng
DROP TABLE IF EXISTS db_top_benh;
CREATE TABLE db_top_benh STORED AS ORC AS
SELECT loai_ky, CAST(CONCAT(nam, '-', LPAD(thang, 2, '0'), '-01') AS DATE) AS ky, CONCAT(nam, '-Q', quy) AS ky_quy,
       CAST(nam AS INT) AS nam, CAST(quy AS INT) AS quy, CAST(thang AS INT) AS thang, ten_benh, so_ca, hang
FROM v_top10_benh;

-- Tái nhập viện trong 30 ngày theo khoa và tháng
DROP TABLE IF EXISTS db_tai_nhap;
CREATE TABLE db_tai_nhap STORED AS ORC AS
SELECT CAST(CONCAT(nam, '-', LPAD(thang, 2, '0'), '-01') AS DATE) AS ky, CONCAT(nam, '-', LPAD(thang, 2, '0')) AS ky_thang,
       nam, thang, khoa, so_luot_ra_vien, so_tai_nhap, ty_le_pct
FROM v_ty_le_tai_nhap;

-- Thời gian nằm viện trung bình theo khoa và bệnh
DROP TABLE IF EXISTS db_nam_vien;
CREATE TABLE db_nam_vien STORED AS ORC AS
SELECT * FROM v_ngay_nam_vien_tb;

-- Bệnh nhân chi phí cao nhất mỗi khoa mỗi tháng
DROP TABLE IF EXISTS db_chi_phi_cao;
CREATE TABLE db_chi_phi_cao STORED AS ORC AS
SELECT CAST(CONCAT(nam, '-', LPAD(thang, 2, '0'), '-01') AS DATE) AS ky, nam, thang, khoa, hang, ma_benh_nhan, tong_chi_phi_bn
FROM v_xep_hang_chi_phi;
