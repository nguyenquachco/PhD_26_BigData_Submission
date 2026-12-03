-- load_data.hql - Nạp dữ liệu từ các bảng staging (CSV trên HDFS) sang các bảng ORC phân vùng
-- Cần đã chạy create_tables.hql, đã đưa CSV lên HDFS và đã đăng ký hàm icd_vn(mã ICD) trả về tên bệnh tiếng Việt trong cơ sở dữ liệu

-- Tên cơ sở dữ liệu: đổi giá trị này khi dùng cho bệnh viện khác
SET hivevar:ten_csdl = benh_vien_demo;
USE ${hivevar:ten_csdl};

-- Bật phân vùng động để Hive tự đưa từng dòng vào đúng phân vùng (nam, thang)
SET hive.exec.dynamic.partition = true;
SET hive.exec.dynamic.partition.mode = nonstrict;
SET hive.exec.max.dynamic.partitions = 5000;
SET hive.exec.max.dynamic.partitions.pernode = 1000;

-- Bảng staging đọc CSV bằng OpenCSVSerde nên các container Tez cần thư viện opencsv, nạp từ HDFS
ADD JAR hdfs://master:9000/user/hadoop/udf/lib/opencsv-5.9.jar;
ADD JAR hdfs://master:9000/user/hadoop/udf/lib/commons-beanutils-1.9.4.jar;
ADD JAR hdfs://master:9000/user/hadoop/udf/lib/commons-collections4-4.1.jar;
ADD JAR hdfs://master:9000/user/hadoop/udf/lib/commons-lang3-3.12.0.jar;
ADD JAR hdfs://master:9000/user/hadoop/udf/lib/commons-text-1.10.0.jar;

-- Cách nạp (áp dụng cho mọi bảng bên dưới)
--  Staging chỉ có kiểu STRING nên mỗi cột được cắt khoảng trắng, đổi chuỗi rỗng thành NULL rồi ép về đúng kiểu của bảng ORC
--  Hai cột cuối của câu SELECT là năm và tháng lấy từ cột thời gian của bảng, Hive dùng chúng làm giá trị phân vùng (nam, thang)
--  Cột ten_benh_vn do hàm icd_vn điền, hàm tự chuẩn hóa mã ICD ghi không chuẩn và cho NULL nếu là mã rác
--  INSERT OVERWRITE chỉ ghi đè các phân vùng (tháng) có trong dữ liệu nguồn, chạy lại không bị nhân đôi dữ liệu
--  Nếu staging chỉ còn các phần mới của một tháng đã nạp thì dùng INSERT INTO để nối thêm, tránh mất phần cũ của tháng đó

INSERT OVERWRITE TABLE benh_nhan PARTITION (nam, thang)
SELECT
  NULLIF(TRIM(ma_benh_nhan), ''),
  NULLIF(TRIM(ho_ten), ''),
  NULLIF(TRIM(gioi_tinh), ''),
  CAST(NULLIF(TRIM(ngay_sinh), '') AS DATE),
  NULLIF(TRIM(dia_chi), ''),
  NULLIF(TRIM(so_dien_thoai), ''),
  NULLIF(TRIM(ma_bhyt), ''),
  NULLIF(TRIM(nhom_mau), ''),
  NULLIF(TRIM(benh_nen), ''),
  CAST(NULLIF(TRIM(ngay_dang_ky), '') AS DATE),
  YEAR(ngay_dang_ky),
  MONTH(ngay_dang_ky)
FROM stg_benh_nhan;

INSERT OVERWRITE TABLE bac_si
SELECT
  NULLIF(TRIM(ma_bac_si), ''),
  NULLIF(TRIM(ho_ten), ''),
  NULLIF(TRIM(gioi_tinh), ''),
  CAST(NULLIF(TRIM(ngay_sinh), '') AS DATE),
  NULLIF(TRIM(chuyen_khoa), ''),
  NULLIF(TRIM(hoc_vi), ''),
  NULLIF(TRIM(so_dien_thoai), ''),
  CAST(NULLIF(TRIM(ngay_vao_lam), '') AS DATE)
FROM stg_bac_si;

INSERT OVERWRITE TABLE nhap_vien PARTITION (nam, thang)
SELECT
  NULLIF(TRIM(ma_luot_kham), ''),
  NULLIF(TRIM(ma_benh_nhan), ''),
  NULLIF(TRIM(ma_bac_si), ''),
  NULLIF(TRIM(khoa), ''),
  NULLIF(TRIM(loai_kham), ''),
  CAST(NULLIF(TRIM(thoi_gian_vao), '') AS TIMESTAMP),
  CAST(NULLIF(TRIM(thoi_gian_ra), '') AS TIMESTAMP),
  CAST(NULLIF(TRIM(so_ngay_dieu_tri), '') AS INT),
  NULLIF(TRIM(ma_icd_chinh), ''),
  NULLIF(TRIM(ket_qua), ''),
  CAST(NULLIF(TRIM(tien_kham), '') AS BIGINT),
  CAST(NULLIF(TRIM(tien_giuong), '') AS BIGINT),
  NULLIF(TRIM(ten_thu_thuat), ''),
  CAST(NULLIF(TRIM(tien_thu_thuat), '') AS BIGINT),
  CAST(NULLIF(TRIM(tien_xet_nghiem), '') AS BIGINT),
  CAST(NULLIF(TRIM(tien_thuoc), '') AS BIGINT),
  CAST(NULLIF(TRIM(tong_chi_phi), '') AS BIGINT),
  CAST(NULLIF(TRIM(ty_le_bhyt), '') AS DOUBLE),
  CAST(NULLIF(TRIM(bhyt_chi_tra), '') AS BIGINT),
  CAST(NULLIF(TRIM(benh_nhan_chi_tra), '') AS BIGINT),
  ${hivevar:ten_csdl}.icd_vn(ma_icd_chinh),
  YEAR(thoi_gian_vao),
  MONTH(thoi_gian_vao)
FROM stg_nhap_vien;

INSERT OVERWRITE TABLE chan_doan_icd PARTITION (nam, thang)
SELECT
  NULLIF(TRIM(ma_luot_kham), ''),
  NULLIF(TRIM(ma_benh_nhan), ''),
  CAST(NULLIF(TRIM(stt), '') AS INT),
  NULLIF(TRIM(ma_icd), ''),
  NULLIF(TRIM(loai_chan_doan), ''),
  NULLIF(TRIM(tinh_chat), ''),
  CAST(NULLIF(TRIM(thoi_gian), '') AS TIMESTAMP),
  ${hivevar:ten_csdl}.icd_vn(ma_icd),
  YEAR(thoi_gian),
  MONTH(thoi_gian)
FROM stg_chan_doan_icd;

INSERT OVERWRITE TABLE don_thuoc PARTITION (nam, thang)
SELECT
  NULLIF(TRIM(ma_dong_thuoc), ''),
  NULLIF(TRIM(ma_luot_kham), ''),
  NULLIF(TRIM(ma_benh_nhan), ''),
  NULLIF(TRIM(ma_bac_si), ''),
  CAST(NULLIF(TRIM(ngay_ke), '') AS TIMESTAMP),
  NULLIF(TRIM(ten_thuoc), ''),
  NULLIF(TRIM(ham_luong), ''),
  NULLIF(TRIM(duong_dung), ''),
  NULLIF(TRIM(lieu_dung), ''),
  CAST(NULLIF(TRIM(so_lan_ngay), '') AS INT),
  CAST(NULLIF(TRIM(so_ngay), '') AS INT),
  CAST(NULLIF(TRIM(so_luong), '') AS INT),
  NULLIF(TRIM(don_vi), ''),
  CAST(NULLIF(TRIM(don_gia), '') AS BIGINT),
  CAST(NULLIF(TRIM(thanh_tien), '') AS BIGINT),
  YEAR(ngay_ke),
  MONTH(ngay_ke)
FROM stg_don_thuoc;

INSERT OVERWRITE TABLE xet_nghiem PARTITION (nam, thang)
SELECT
  NULLIF(TRIM(ma_xet_nghiem), ''),
  NULLIF(TRIM(ma_luot_kham), ''),
  NULLIF(TRIM(ma_benh_nhan), ''),
  NULLIF(TRIM(ma_bac_si_chi_dinh), ''),
  CAST(NULLIF(TRIM(thoi_gian_lay_mau), '') AS TIMESTAMP),
  NULLIF(TRIM(ten_xet_nghiem), ''),
  NULLIF(TRIM(ket_qua), ''),
  NULLIF(TRIM(don_vi), ''),
  CAST(NULLIF(TRIM(nguong_duoi), '') AS DOUBLE),
  CAST(NULLIF(TRIM(nguong_tren), '') AS DOUBLE),
  NULLIF(TRIM(co_bat_thuong), ''),
  CAST(NULLIF(TRIM(don_gia), '') AS BIGINT),
  YEAR(thoi_gian_lay_mau),
  MONTH(thoi_gian_lay_mau)
FROM stg_xet_nghiem;

INSERT OVERWRITE TABLE thanh_toan PARTITION (nam, thang)
SELECT
  NULLIF(TRIM(ma_hoa_don), ''),
  NULLIF(TRIM(ma_luot_kham), ''),
  NULLIF(TRIM(ma_benh_nhan), ''),
  CAST(NULLIF(TRIM(thoi_gian_thanh_toan), '') AS TIMESTAMP),
  NULLIF(TRIM(loai_kham), ''),
  CAST(NULLIF(TRIM(tong_chi_phi), '') AS BIGINT),
  CAST(NULLIF(TRIM(bhyt_chi_tra), '') AS BIGINT),
  CAST(NULLIF(TRIM(mien_giam), '') AS BIGINT),
  NULLIF(TRIM(ly_do_mien_giam), ''),
  CAST(NULLIF(TRIM(benh_nhan_phai_tra), '') AS BIGINT),
  CAST(NULLIF(TRIM(da_tam_ung), '') AS BIGINT),
  CAST(NULLIF(TRIM(so_lan_tam_ung), '') AS INT),
  CAST(NULLIF(TRIM(thu_them), '') AS BIGINT),
  CAST(NULLIF(TRIM(hoan_tra), '') AS BIGINT),
  CAST(NULLIF(TRIM(da_thu), '') AS BIGINT),
  CAST(NULLIF(TRIM(con_no), '') AS BIGINT),
  NULLIF(TRIM(hinh_thuc_thanh_toan), ''),
  NULLIF(TRIM(trang_thai), ''),
  CAST(NULLIF(TRIM(ngay_tat_toan), '') AS TIMESTAMP),
  NULLIF(TRIM(thu_ngan), ''),
  YEAR(thoi_gian_thanh_toan),
  MONTH(thoi_gian_thanh_toan)
FROM stg_thanh_toan;
