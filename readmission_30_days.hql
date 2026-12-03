-- readmission_30_days.hql - Phân tích 3: Tỷ lệ tái nhập viện trong 30 ngày (self-join bảng nhập viện)
SET hivevar:ten_csdl = benh_vien_demo;
USE ${hivevar:ten_csdl};

-- a là các lượt đã ra viện (loại tử vong và chuyển viện), b là các lượt nhập viện của cùng bệnh nhân
-- Tái nhập viện: có lượt b khác bắt đầu sau khi a ra viện và trong vòng 30 ngày
-- COUNT(DISTINCT ...) tránh đếm lặp khi một lượt a có nhiều lượt b theo sau
CREATE OR REPLACE VIEW v_ty_le_tai_nhap AS
SELECT
  a.khoa, a.nam, a.thang,
  COUNT(DISTINCT a.ma_luot_kham) AS so_luot_ra_vien,
  COUNT(DISTINCT IF(b.ma_luot_kham IS NULL, NULL, a.ma_luot_kham)) AS so_tai_nhap,
  ROUND(100 * COUNT(DISTINCT IF(b.ma_luot_kham IS NULL, NULL, a.ma_luot_kham)) / COUNT(DISTINCT a.ma_luot_kham), 2) AS ty_le_pct
FROM (SELECT ma_luot_kham, ma_benh_nhan, khoa, nam, thang, thoi_gian_ra
      FROM nhap_vien
      WHERE loai_kham IN ('Nội trú', 'Cấp cứu') AND ket_qua NOT IN ('Tử vong', 'Chuyển viện')
        AND thoi_gian_ra >= thoi_gian_vao) a
LEFT JOIN (SELECT ma_luot_kham, ma_benh_nhan, thoi_gian_vao
           FROM nhap_vien
           WHERE loai_kham IN ('Nội trú', 'Cấp cứu')) b
  ON a.ma_benh_nhan = b.ma_benh_nhan
 AND a.ma_luot_kham <> b.ma_luot_kham
 AND b.thoi_gian_vao > a.thoi_gian_ra
 AND b.thoi_gian_vao <= a.thoi_gian_ra + INTERVAL '30' DAY
GROUP BY a.khoa, a.nam, a.thang;

SELECT * FROM v_ty_le_tai_nhap ORDER BY nam, thang, khoa;
