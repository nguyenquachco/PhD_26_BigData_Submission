-- top10_diseases.hql - Phân tích 1: Top 10 bệnh phổ biến nhất theo tháng, quý và năm (GROUP BY + ROLLUP)
-- Cần đã chạy create_tables.hql và load_data.hql (cột ten_benh_vn là tên bệnh tiếng Việt do hàm UDF icd_vn điền khi nạp)
-- Mỗi file phân tích tạo một view (để Superset dùng trực tiếp) rồi có một câu SELECT xem kết quả

-- Tên cơ sở dữ liệu: đổi giá trị này khi dùng cho bệnh viện khác
SET hivevar:ten_csdl = benh_vien_demo;
USE ${hivevar:ten_csdl};

-- ROLLUP bỏ dần cột từ phải sang trái nên một lần quét cho ra các mức: tháng, quý, năm và toàn kỳ
-- GROUPING__ID cho biết mức nào của ROLLUP: 0 là tháng, 1 là quý, 3 là năm, 7 là toàn kỳ, 15 là dòng tổng của mọi bệnh (bị loại)
-- ROW_NUMBER xếp hạng bệnh trong từng kỳ rồi giữ 10 bệnh đầu
CREATE OR REPLACE VIEW v_top10_benh AS
SELECT
  CASE gid WHEN 0 THEN 'thang' WHEN 1 THEN 'quy' WHEN 3 THEN 'nam' ELSE 'toan_ky' END AS loai_ky,
  nam, quy, thang, ten_benh, so_ca, hang
FROM (
  SELECT gid, nam, quy, thang, ten_benh, so_ca,
         ROW_NUMBER() OVER (PARTITION BY gid, nam, quy, thang ORDER BY so_ca DESC) AS hang
  FROM (
    SELECT ten_benh, nam, quy, thang, COUNT(*) AS so_ca, GROUPING__ID AS gid
    FROM (SELECT ten_benh_vn AS ten_benh, nam, CEIL(thang / 3) AS quy, thang FROM nhap_vien) t
    WHERE ten_benh IS NOT NULL
    GROUP BY ten_benh, nam, quy, thang WITH ROLLUP
    HAVING GROUPING__ID <> 15
  ) a
) b
WHERE hang <= 10;

-- Xem kết quả theo năm
SELECT * FROM v_top10_benh WHERE loai_ky = 'nam' ORDER BY nam, hang;
