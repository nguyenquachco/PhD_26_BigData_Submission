-- top_cost_patients.hql - Phân tích 4: Xếp hạng bệnh nhân chi phí cao nhất trong từng khoa mỗi tháng (RANK)
SET hivevar:ten_csdl = benh_vien_demo;
USE ${hivevar:ten_csdl};

-- Chỉ lấy lượt khám có tổng chi phí bằng tổng các khoản, để loại các bản ghi bị lỗi chi phí (âm hoặc gấp nhiều lần)
-- RANK cho các bệnh nhân bằng chi phí cùng một hạng, giữ 10 hạng đầu của mỗi khoa trong mỗi tháng
CREATE OR REPLACE VIEW v_xep_hang_chi_phi AS
SELECT khoa, nam, thang, ma_benh_nhan, tong_chi_phi_bn, hang
FROM (
  SELECT khoa, nam, thang, ma_benh_nhan, SUM(tong_chi_phi) AS tong_chi_phi_bn,
         RANK() OVER (PARTITION BY khoa, nam, thang ORDER BY SUM(tong_chi_phi) DESC) AS hang
  FROM nhap_vien
  WHERE tong_chi_phi = tien_kham + tien_giuong + tien_thu_thuat + tien_xet_nghiem + tien_thuoc
  GROUP BY khoa, nam, thang, ma_benh_nhan
) t
WHERE hang <= 10;

SELECT * FROM v_xep_hang_chi_phi ORDER BY nam, thang, khoa, hang;
