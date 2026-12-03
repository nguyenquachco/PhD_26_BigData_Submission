-- monthly_report.hql - Báo cáo tháng xuất ra CSV trên HDFS
-- Cần đặt biến nam và thang của tháng cần báo cáo trước khi chạy (ứng dụng đặt bằng monthly_report.py)
-- Cần đã tạo các view của ba file phân tích (top10_diseases.hql, readmission_30_days.hql, top_cost_patients.hql)

-- Tên cơ sở dữ liệu: đổi giá trị này khi dùng cho bệnh viện khác
SET hivevar:ten_csdl = benh_vien_demo;
USE ${hivevar:ten_csdl};

-- Mỗi câu INSERT OVERWRITE DIRECTORY ghi một thư mục CSV trên HDFS: các cột cách nhau bằng dấu phẩy, NULL thành ô rỗng, không có dòng tiêu đề
-- Chạy lại cùng tháng sẽ ghi đè kết quả cũ
-- Báo cáo 1: tổng quan theo khoa (tổng chi phí chỉ cộng các lượt có chi phí khớp tổng các khoản)
INSERT OVERWRITE DIRECTORY '/data/medical/reports/${hivevar:ten_csdl}/${hivevar:nam}-${hivevar:thang}/summary'
ROW FORMAT DELIMITED FIELDS TERMINATED BY ',' NULL DEFINED AS ''
SELECT khoa,
       COUNT(*) AS so_luot_kham,
       SUM(IF(loai_kham IN ('Nội trú', 'Cấp cứu'), 1, 0)) AS so_noi_tru_cap_cuu,
       SUM(IF(tong_chi_phi = tien_kham + tien_giuong + tien_thu_thuat + tien_xet_nghiem + tien_thuoc, tong_chi_phi, 0)) AS tong_chi_phi,
       ROUND(AVG(IF(loai_kham IN ('Nội trú', 'Cấp cứu'), so_ngay_dieu_tri, NULL)), 2) AS ngay_dieu_tri_tb,
       SUM(IF(ket_qua = 'Tử vong', 1, 0)) AS so_tu_vong
FROM nhap_vien
WHERE nam = ${hivevar:nam} AND thang = ${hivevar:thang}
GROUP BY khoa
ORDER BY khoa;

-- Báo cáo 2: top 10 bệnh phổ biến nhất của tháng (tên bệnh có dấu phẩy nên đặt trong dấu nháy kép)
INSERT OVERWRITE DIRECTORY '/data/medical/reports/${hivevar:ten_csdl}/${hivevar:nam}-${hivevar:thang}/top_diseases'
ROW FORMAT DELIMITED FIELDS TERMINATED BY ',' NULL DEFINED AS ''
SELECT hang, CONCAT('"', REPLACE(ten_benh, '"', '""'), '"') AS ten_benh, so_ca
FROM v_top10_benh
WHERE loai_ky = 'thang' AND nam = ${hivevar:nam} AND thang = ${hivevar:thang}
ORDER BY hang;

-- Báo cáo 3: tỷ lệ tái nhập viện trong 30 ngày theo khoa (các lượt đã ra viện có thời điểm nhập viện trong tháng)
INSERT OVERWRITE DIRECTORY '/data/medical/reports/${hivevar:ten_csdl}/${hivevar:nam}-${hivevar:thang}/readmission'
ROW FORMAT DELIMITED FIELDS TERMINATED BY ',' NULL DEFINED AS ''
SELECT khoa, so_luot_ra_vien, so_tai_nhap, ty_le_pct
FROM v_ty_le_tai_nhap
WHERE nam = ${hivevar:nam} AND thang = ${hivevar:thang}
ORDER BY khoa;

-- Báo cáo 4: 3 bệnh nhân chi phí cao nhất của mỗi khoa
INSERT OVERWRITE DIRECTORY '/data/medical/reports/${hivevar:ten_csdl}/${hivevar:nam}-${hivevar:thang}/top_cost_patients'
ROW FORMAT DELIMITED FIELDS TERMINATED BY ',' NULL DEFINED AS ''
SELECT khoa, hang, ma_benh_nhan, tong_chi_phi_bn
FROM v_xep_hang_chi_phi
WHERE nam = ${hivevar:nam} AND thang = ${hivevar:thang} AND hang <= 3
ORDER BY khoa, hang;
