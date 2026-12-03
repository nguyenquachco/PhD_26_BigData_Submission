-- avg_length_of_stay.hql - Phân tích 2: Thời gian nằm viện trung bình theo khoa và loại bệnh (Window AVG)
SET hivevar:ten_csdl = benh_vien_demo;
USE ${hivevar:ten_csdl};

-- Chỉ tính các đợt nội trú và cấp cứu (ngoại trú không nằm viện)
-- AVG ... OVER tính ba mức trên cùng một dòng: theo khoa và bệnh, theo khoa, và toàn bệnh viện, để so sánh mà không cần join
-- DISTINCT gộp các dòng trùng giá trị vì hàm cửa sổ giữ nguyên số dòng gốc
CREATE OR REPLACE VIEW v_ngay_nam_vien_tb AS
SELECT DISTINCT
  khoa, ten_benh,
  COUNT(*) OVER (PARTITION BY khoa, ten_benh) AS so_luot,
  ROUND(AVG(so_ngay_dieu_tri) OVER (PARTITION BY khoa, ten_benh), 2) AS ngay_tb_khoa_benh,
  ROUND(AVG(so_ngay_dieu_tri) OVER (PARTITION BY khoa), 2) AS ngay_tb_khoa,
  ROUND(AVG(so_ngay_dieu_tri) OVER (), 2) AS ngay_tb_toan_vien
FROM (SELECT khoa, ten_benh_vn AS ten_benh, so_ngay_dieu_tri
      FROM nhap_vien
      WHERE loai_kham IN ('Nội trú', 'Cấp cứu') AND so_ngay_dieu_tri >= 0) t
WHERE ten_benh IS NOT NULL;

SELECT * FROM v_ngay_nam_vien_tb ORDER BY khoa, ngay_tb_khoa_benh DESC;
