-- abnormal_costs.hql - Kiểm tra chất lượng dữ liệu: phát hiện chi phí bất thường của các lượt nhập viện
-- Cần đã chạy create_tables.hql và load_data.hql

-- Tên cơ sở dữ liệu: đổi giá trị này khi dùng cho bệnh viện khác
SET hivevar:ten_csdl = benh_vien_demo;
USE ${hivevar:ten_csdl};

-- Hệ số k của quy tắc IQR: lượt khám bị coi là quá cao nếu chi phí lớn hơn Q3 + k nhân (Q3 - Q1) của cùng khoa và loại khám
SET hivevar:he_so_iqr = 10;

-- Một lượt khám bất thường nếu thuộc một trong ba trường hợp, ly_do ghi trường hợp đầu tiên đúng:
--  chi phí âm, tổng chi phí khác tổng các khoản thành phần (lỗi nhập hoặc nhân sai), hoặc vượt ngưỡng IQR
-- PERCENTILE_APPROX tính gần đúng Q1 và Q3 theo từng khoa và loại khám (chỉ trên các lượt có chi phí không âm)
-- Quy tắc IQR chỉ để rà soát vì chi phí phẫu thuật cao là bình thường, hai trường hợp đầu gần như chắc chắn là lỗi
-- Kết quả lưu vào bảng để dashboard đọc ngay, chạy lại script sẽ ghi đè kết quả cũ (sau khi nạp thêm dữ liệu hãy chạy lại)
CREATE TABLE IF NOT EXISTS kq_chi_phi_bat_thuong (
  ma_luot_kham STRING, ma_benh_nhan STRING, khoa STRING, loai_kham STRING, thoi_gian_vao TIMESTAMP,
  tong_chi_phi BIGINT, tong_cac_khoan BIGINT, nguong_tren DOUBLE, ly_do STRING
) STORED AS ORC;

INSERT OVERWRITE TABLE kq_chi_phi_bat_thuong
SELECT n.ma_luot_kham, n.ma_benh_nhan, n.khoa, n.loai_kham, n.thoi_gian_vao, n.tong_chi_phi,
       n.tien_kham + n.tien_giuong + n.tien_thu_thuat + n.tien_xet_nghiem + n.tien_thuoc AS tong_cac_khoan,
       ROUND(g.q3 + ${hivevar:he_so_iqr} * (g.q3 - g.q1)) AS nguong_tren,
       CASE WHEN n.tong_chi_phi < 0 THEN 'Chi phí âm'
            WHEN n.tong_chi_phi <> n.tien_kham + n.tien_giuong + n.tien_thu_thuat + n.tien_xet_nghiem + n.tien_thuoc THEN 'Lệch tổng các khoản'
            ELSE 'Vượt ngưỡng IQR' END AS ly_do
FROM nhap_vien n
JOIN (SELECT khoa, loai_kham, p[0] AS q1, p[1] AS q3
      FROM (SELECT khoa, loai_kham, PERCENTILE_APPROX(CAST(tong_chi_phi AS DOUBLE), ARRAY(0.25, 0.75)) AS p
            FROM nhap_vien WHERE tong_chi_phi >= 0 GROUP BY khoa, loai_kham) x) g
  ON n.khoa = g.khoa AND n.loai_kham = g.loai_kham
WHERE n.tong_chi_phi < 0
   OR n.tong_chi_phi <> n.tien_kham + n.tien_giuong + n.tien_thu_thuat + n.tien_xet_nghiem + n.tien_thuoc
   OR CAST(n.tong_chi_phi AS DOUBLE) > g.q3 + ${hivevar:he_so_iqr} * (g.q3 - g.q1);

-- Số lượt khám theo từng lý do
SELECT ly_do, COUNT(*) AS so_luot FROM kq_chi_phi_bat_thuong GROUP BY ly_do ORDER BY so_luot DESC;
