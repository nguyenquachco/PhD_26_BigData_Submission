-- null_rate.hql - Kiểm tra chất lượng dữ liệu: tỷ lệ giá trị NULL của từng cột ở các bảng ORC
-- Cần đã chạy create_tables.hql và load_data.hql

-- Tên cơ sở dữ liệu: đổi giá trị này khi dùng cho bệnh viện khác
SET hivevar:ten_csdl = benh_vien_demo;
USE ${hivevar:ten_csdl};

-- Bảng kết quả (Superset dùng trực tiếp được), chạy lại script sẽ ghi kết quả mới
CREATE TABLE IF NOT EXISTS kq_ty_le_null (bang STRING, cot STRING, so_null BIGINT, tong_dong BIGINT, ty_le_pct DOUBLE) STORED AS ORC;

-- Mỗi bảng một câu INSERT (gộp cả 7 bảng vào một câu sẽ vượt giới hạn bộ đếm của Tez), câu đầu OVERWRITE để xóa kết quả cũ
-- COUNT(cột) chỉ đếm giá trị khác NULL nên số NULL của cột = tổng số dòng - COUNT(cột)
-- stack biến một dòng nhiều cột thành mỗi cột một dòng (tên cột, số NULL, tổng số dòng)
-- Chuỗi rỗng trong CSV đã được load_data.hql đổi thành NULL nên cũng được tính là NULL
INSERT OVERWRITE TABLE kq_ty_le_null
SELECT 'benh_nhan', cot, so_null, tong_dong, ROUND(100 * so_null / tong_dong, 2)
FROM (SELECT stack(10,
  'ma_benh_nhan', s.tong - s.c1, s.tong, 'ho_ten', s.tong - s.c2, s.tong, 'gioi_tinh', s.tong - s.c3, s.tong,
  'ngay_sinh', s.tong - s.c4, s.tong, 'dia_chi', s.tong - s.c5, s.tong, 'so_dien_thoai', s.tong - s.c6, s.tong,
  'ma_bhyt', s.tong - s.c7, s.tong, 'nhom_mau', s.tong - s.c8, s.tong, 'benh_nen', s.tong - s.c9, s.tong,
  'ngay_dang_ky', s.tong - s.c10, s.tong) AS (cot, so_null, tong_dong)
      FROM (SELECT COUNT(*) AS tong,
        COUNT(ma_benh_nhan) AS c1, COUNT(ho_ten) AS c2, COUNT(gioi_tinh) AS c3, COUNT(ngay_sinh) AS c4, COUNT(dia_chi)
        AS c5, COUNT(so_dien_thoai) AS c6, COUNT(ma_bhyt) AS c7, COUNT(nhom_mau) AS c8, COUNT(benh_nen) AS c9,
        COUNT(ngay_dang_ky) AS c10
      FROM benh_nhan) s) u;

INSERT INTO TABLE kq_ty_le_null
SELECT 'bac_si', cot, so_null, tong_dong, ROUND(100 * so_null / tong_dong, 2)
FROM (SELECT stack(8,
  'ma_bac_si', s.tong - s.c1, s.tong, 'ho_ten', s.tong - s.c2, s.tong, 'gioi_tinh', s.tong - s.c3, s.tong,
  'ngay_sinh', s.tong - s.c4, s.tong, 'chuyen_khoa', s.tong - s.c5, s.tong, 'hoc_vi', s.tong - s.c6, s.tong,
  'so_dien_thoai', s.tong - s.c7, s.tong, 'ngay_vao_lam', s.tong - s.c8, s.tong) AS (cot, so_null, tong_dong)
      FROM (SELECT COUNT(*) AS tong,
        COUNT(ma_bac_si) AS c1, COUNT(ho_ten) AS c2, COUNT(gioi_tinh) AS c3, COUNT(ngay_sinh) AS c4,
        COUNT(chuyen_khoa) AS c5, COUNT(hoc_vi) AS c6, COUNT(so_dien_thoai) AS c7, COUNT(ngay_vao_lam) AS c8
      FROM bac_si) s) u;

INSERT INTO TABLE kq_ty_le_null
SELECT 'nhap_vien', cot, so_null, tong_dong, ROUND(100 * so_null / tong_dong, 2)
FROM (SELECT stack(21,
  'ma_luot_kham', s.tong - s.c1, s.tong, 'ma_benh_nhan', s.tong - s.c2, s.tong, 'ma_bac_si', s.tong - s.c3, s.tong,
  'khoa', s.tong - s.c4, s.tong, 'loai_kham', s.tong - s.c5, s.tong, 'thoi_gian_vao', s.tong - s.c6, s.tong,
  'thoi_gian_ra', s.tong - s.c7, s.tong, 'so_ngay_dieu_tri', s.tong - s.c8, s.tong, 'ma_icd_chinh', s.tong - s.c9,
  s.tong, 'ket_qua', s.tong - s.c10, s.tong, 'tien_kham', s.tong - s.c11, s.tong, 'tien_giuong', s.tong - s.c12,
  s.tong, 'ten_thu_thuat', s.tong - s.c13, s.tong, 'tien_thu_thuat', s.tong - s.c14, s.tong, 'tien_xet_nghiem', s.tong
  - s.c15, s.tong, 'tien_thuoc', s.tong - s.c16, s.tong, 'tong_chi_phi', s.tong - s.c17, s.tong, 'ty_le_bhyt', s.tong
  - s.c18, s.tong, 'bhyt_chi_tra', s.tong - s.c19, s.tong, 'benh_nhan_chi_tra', s.tong - s.c20, s.tong, 'ten_benh_vn',
  s.tong - s.c21, s.tong) AS (cot, so_null, tong_dong)
      FROM (SELECT COUNT(*) AS tong,
        COUNT(ma_luot_kham) AS c1, COUNT(ma_benh_nhan) AS c2, COUNT(ma_bac_si) AS c3, COUNT(khoa) AS c4,
        COUNT(loai_kham) AS c5, COUNT(thoi_gian_vao) AS c6, COUNT(thoi_gian_ra) AS c7, COUNT(so_ngay_dieu_tri) AS c8,
        COUNT(ma_icd_chinh) AS c9, COUNT(ket_qua) AS c10, COUNT(tien_kham) AS c11, COUNT(tien_giuong) AS c12,
        COUNT(ten_thu_thuat) AS c13, COUNT(tien_thu_thuat) AS c14, COUNT(tien_xet_nghiem) AS c15, COUNT(tien_thuoc) AS
        c16, COUNT(tong_chi_phi) AS c17, COUNT(ty_le_bhyt) AS c18, COUNT(bhyt_chi_tra) AS c19,
        COUNT(benh_nhan_chi_tra) AS c20, COUNT(ten_benh_vn) AS c21
      FROM nhap_vien) s) u;

INSERT INTO TABLE kq_ty_le_null
SELECT 'chan_doan_icd', cot, so_null, tong_dong, ROUND(100 * so_null / tong_dong, 2)
FROM (SELECT stack(8,
  'ma_luot_kham', s.tong - s.c1, s.tong, 'ma_benh_nhan', s.tong - s.c2, s.tong, 'stt', s.tong - s.c3, s.tong,
  'ma_icd', s.tong - s.c4, s.tong, 'loai_chan_doan', s.tong - s.c5, s.tong, 'tinh_chat', s.tong - s.c6, s.tong,
  'thoi_gian', s.tong - s.c7, s.tong, 'ten_benh_vn', s.tong - s.c8, s.tong) AS (cot, so_null, tong_dong)
      FROM (SELECT COUNT(*) AS tong,
        COUNT(ma_luot_kham) AS c1, COUNT(ma_benh_nhan) AS c2, COUNT(stt) AS c3, COUNT(ma_icd) AS c4,
        COUNT(loai_chan_doan) AS c5, COUNT(tinh_chat) AS c6, COUNT(thoi_gian) AS c7, COUNT(ten_benh_vn) AS c8
      FROM chan_doan_icd) s) u;

INSERT INTO TABLE kq_ty_le_null
SELECT 'don_thuoc', cot, so_null, tong_dong, ROUND(100 * so_null / tong_dong, 2)
FROM (SELECT stack(15,
  'ma_dong_thuoc', s.tong - s.c1, s.tong, 'ma_luot_kham', s.tong - s.c2, s.tong, 'ma_benh_nhan', s.tong - s.c3,
  s.tong, 'ma_bac_si', s.tong - s.c4, s.tong, 'ngay_ke', s.tong - s.c5, s.tong, 'ten_thuoc', s.tong - s.c6, s.tong,
  'ham_luong', s.tong - s.c7, s.tong, 'duong_dung', s.tong - s.c8, s.tong, 'lieu_dung', s.tong - s.c9, s.tong,
  'so_lan_ngay', s.tong - s.c10, s.tong, 'so_ngay', s.tong - s.c11, s.tong, 'so_luong', s.tong - s.c12, s.tong,
  'don_vi', s.tong - s.c13, s.tong, 'don_gia', s.tong - s.c14, s.tong, 'thanh_tien', s.tong - s.c15, s.tong) AS (cot, so_null, tong_dong)
      FROM (SELECT COUNT(*) AS tong,
        COUNT(ma_dong_thuoc) AS c1, COUNT(ma_luot_kham) AS c2, COUNT(ma_benh_nhan) AS c3, COUNT(ma_bac_si) AS c4,
        COUNT(ngay_ke) AS c5, COUNT(ten_thuoc) AS c6, COUNT(ham_luong) AS c7, COUNT(duong_dung) AS c8,
        COUNT(lieu_dung) AS c9, COUNT(so_lan_ngay) AS c10, COUNT(so_ngay) AS c11, COUNT(so_luong) AS c12,
        COUNT(don_vi) AS c13, COUNT(don_gia) AS c14, COUNT(thanh_tien) AS c15
      FROM don_thuoc) s) u;

INSERT INTO TABLE kq_ty_le_null
SELECT 'xet_nghiem', cot, so_null, tong_dong, ROUND(100 * so_null / tong_dong, 2)
FROM (SELECT stack(12,
  'ma_xet_nghiem', s.tong - s.c1, s.tong, 'ma_luot_kham', s.tong - s.c2, s.tong, 'ma_benh_nhan', s.tong - s.c3,
  s.tong, 'ma_bac_si_chi_dinh', s.tong - s.c4, s.tong, 'thoi_gian_lay_mau', s.tong - s.c5, s.tong, 'ten_xet_nghiem',
  s.tong - s.c6, s.tong, 'ket_qua', s.tong - s.c7, s.tong, 'don_vi', s.tong - s.c8, s.tong, 'nguong_duoi', s.tong -
  s.c9, s.tong, 'nguong_tren', s.tong - s.c10, s.tong, 'co_bat_thuong', s.tong - s.c11, s.tong, 'don_gia', s.tong -
  s.c12, s.tong) AS (cot, so_null, tong_dong)
      FROM (SELECT COUNT(*) AS tong,
        COUNT(ma_xet_nghiem) AS c1, COUNT(ma_luot_kham) AS c2, COUNT(ma_benh_nhan) AS c3, COUNT(ma_bac_si_chi_dinh) AS
        c4, COUNT(thoi_gian_lay_mau) AS c5, COUNT(ten_xet_nghiem) AS c6, COUNT(ket_qua) AS c7, COUNT(don_vi) AS c8,
        COUNT(nguong_duoi) AS c9, COUNT(nguong_tren) AS c10, COUNT(co_bat_thuong) AS c11, COUNT(don_gia) AS c12
      FROM xet_nghiem) s) u;

INSERT INTO TABLE kq_ty_le_null
SELECT 'thanh_toan', cot, so_null, tong_dong, ROUND(100 * so_null / tong_dong, 2)
FROM (SELECT stack(20,
  'ma_hoa_don', s.tong - s.c1, s.tong, 'ma_luot_kham', s.tong - s.c2, s.tong, 'ma_benh_nhan', s.tong - s.c3, s.tong,
  'thoi_gian_thanh_toan', s.tong - s.c4, s.tong, 'loai_kham', s.tong - s.c5, s.tong, 'tong_chi_phi', s.tong - s.c6,
  s.tong, 'bhyt_chi_tra', s.tong - s.c7, s.tong, 'mien_giam', s.tong - s.c8, s.tong, 'ly_do_mien_giam', s.tong - s.c9,
  s.tong, 'benh_nhan_phai_tra', s.tong - s.c10, s.tong, 'da_tam_ung', s.tong - s.c11, s.tong, 'so_lan_tam_ung', s.tong
  - s.c12, s.tong, 'thu_them', s.tong - s.c13, s.tong, 'hoan_tra', s.tong - s.c14, s.tong, 'da_thu', s.tong - s.c15,
  s.tong, 'con_no', s.tong - s.c16, s.tong, 'hinh_thuc_thanh_toan', s.tong - s.c17, s.tong, 'trang_thai', s.tong -
  s.c18, s.tong, 'ngay_tat_toan', s.tong - s.c19, s.tong, 'thu_ngan', s.tong - s.c20, s.tong) AS (cot, so_null, tong_dong)
      FROM (SELECT COUNT(*) AS tong,
        COUNT(ma_hoa_don) AS c1, COUNT(ma_luot_kham) AS c2, COUNT(ma_benh_nhan) AS c3, COUNT(thoi_gian_thanh_toan) AS
        c4, COUNT(loai_kham) AS c5, COUNT(tong_chi_phi) AS c6, COUNT(bhyt_chi_tra) AS c7, COUNT(mien_giam) AS c8,
        COUNT(ly_do_mien_giam) AS c9, COUNT(benh_nhan_phai_tra) AS c10, COUNT(da_tam_ung) AS c11,
        COUNT(so_lan_tam_ung) AS c12, COUNT(thu_them) AS c13, COUNT(hoan_tra) AS c14, COUNT(da_thu) AS c15,
        COUNT(con_no) AS c16, COUNT(hinh_thuc_thanh_toan) AS c17, COUNT(trang_thai) AS c18, COUNT(ngay_tat_toan) AS
        c19, COUNT(thu_ngan) AS c20
      FROM thanh_toan) s) u;

-- Chỉ xem các cột có NULL, nhiều nhất trước
SELECT * FROM kq_ty_le_null WHERE so_null > 0 ORDER BY ty_le_pct DESC, bang, cot;
