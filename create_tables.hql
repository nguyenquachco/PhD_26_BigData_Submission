-- create_tables.hql - Yêu cầu 1: tạo cơ sở dữ liệu và các bảng Hive
-- Dữ liệu nguồn: các file part-*.csv.gz do data_gen/gen_medical_data.py sinh ra, đã đưa lên HDFS tại /data/medical/raw/<tên CSDL>/<tên bảng>
-- Mỗi bảng gồm stg_<bảng> (bảng staging đọc CSV thô trên HDFS) và <bảng> (bảng chính ORC phân vùng theo năm và tháng)
-- Các lệnh ngăn cách bằng dấu chấm phẩy, chú thích không có dấu chấm phẩy nên có thể tách lệnh để chạy bằng PyHive
-- Phải chạy toàn bộ script trên cùng một kết nối vì biến chỉ có hiệu lực trong một phiên

-- Tên cơ sở dữ liệu, cũng là tên thư mục dữ liệu thô trên HDFS: đổi giá trị này khi dùng cho bệnh viện khác
SET hivevar:ten_csdl = benh_vien_demo;

CREATE DATABASE IF NOT EXISTS ${hivevar:ten_csdl};
USE ${hivevar:ten_csdl};

-- Bảng staging (áp dụng cho mọi bảng bên dưới)
--  Là bảng EXTERNAL trỏ vào thư mục CSV nén trên HDFS, để Hive đọc được file thô mà không sao chép dữ liệu (xóa bảng không mất file)
--  Cần có vì không thể nạp thẳng CSV vào bảng ORC, phải đọc qua staging rồi INSERT ... SELECT (ép kiểu, tách năm và tháng, chuẩn hóa mã ICD bằng UDF)
--  Mọi cột là STRING vì CSV không có kiểu và có thể có ô rỗng hoặc sai định dạng
--  OpenCSVSerde đọc đúng giá trị đặt trong dấu nháy kép có chứa dấu phẩy, skip.header.line.count bỏ dòng tiêu đề của mỗi file
--  Khi truy vấn bảng staging bằng Tez cần ADD JAR các thư viện opencsv trên HDFS
-- Bảng chính (áp dụng cho mọi bảng bên dưới): ORC nén SNAPPY
--  nam và thang là hai cột phân vùng khai báo trong PARTITIONED BY (Hive tự thêm vào cuối bảng nên không khai báo lại trong danh sách cột)
--  khi nạp, điền nam và thang bằng YEAR và MONTH của cột thời gian của bảng
--  nhap_vien và chan_doan_icd có thêm cột ten_benh_vn là tên bệnh tiếng Việt, điền bằng hàm icd_vn khi nạp từ bảng staging

-- Bảng benh_nhan (bệnh nhân): phân vùng theo cột ngay_dang_ky
CREATE EXTERNAL TABLE IF NOT EXISTS stg_benh_nhan (
  ma_benh_nhan STRING,
  ho_ten STRING,
  gioi_tinh STRING,
  ngay_sinh STRING,
  dia_chi STRING,
  so_dien_thoai STRING,
  ma_bhyt STRING,
  nhom_mau STRING,
  benh_nen STRING,
  ngay_dang_ky STRING
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES ('separatorChar' = ',', 'quoteChar' = '"', 'escapeChar' = '\\')
STORED AS TEXTFILE
LOCATION '/data/medical/raw/${hivevar:ten_csdl}/benh_nhan'
TBLPROPERTIES ('skip.header.line.count' = '1');

CREATE TABLE IF NOT EXISTS benh_nhan (
  ma_benh_nhan STRING,
  ho_ten STRING,
  gioi_tinh STRING,
  ngay_sinh DATE,
  dia_chi STRING,
  so_dien_thoai STRING,
  ma_bhyt STRING,
  nhom_mau STRING,
  benh_nen STRING,
  ngay_dang_ky DATE
)
PARTITIONED BY (nam INT, thang INT)
STORED AS ORC
TBLPROPERTIES ('orc.compress' = 'SNAPPY');

-- Bảng bac_si (bác sĩ): danh mục nhỏ khoảng 3000 dòng, không có cột thời gian nên không phân vùng
CREATE EXTERNAL TABLE IF NOT EXISTS stg_bac_si (
  ma_bac_si STRING,
  ho_ten STRING,
  gioi_tinh STRING,
  ngay_sinh STRING,
  chuyen_khoa STRING,
  hoc_vi STRING,
  so_dien_thoai STRING,
  ngay_vao_lam STRING
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES ('separatorChar' = ',', 'quoteChar' = '"', 'escapeChar' = '\\')
STORED AS TEXTFILE
LOCATION '/data/medical/raw/${hivevar:ten_csdl}/bac_si'
TBLPROPERTIES ('skip.header.line.count' = '1');

CREATE TABLE IF NOT EXISTS bac_si (
  ma_bac_si STRING,
  ho_ten STRING,
  gioi_tinh STRING,
  ngay_sinh DATE,
  chuyen_khoa STRING,
  hoc_vi STRING,
  so_dien_thoai STRING,
  ngay_vao_lam DATE
)
STORED AS ORC
TBLPROPERTIES ('orc.compress' = 'SNAPPY');

-- Bảng nhap_vien (nhập viện): phân vùng theo cột thoi_gian_vao
CREATE EXTERNAL TABLE IF NOT EXISTS stg_nhap_vien (
  ma_luot_kham STRING,
  ma_benh_nhan STRING,
  ma_bac_si STRING,
  khoa STRING,
  loai_kham STRING,
  thoi_gian_vao STRING,
  thoi_gian_ra STRING,
  so_ngay_dieu_tri STRING,
  ma_icd_chinh STRING,
  ket_qua STRING,
  tien_kham STRING,
  tien_giuong STRING,
  ten_thu_thuat STRING,
  tien_thu_thuat STRING,
  tien_xet_nghiem STRING,
  tien_thuoc STRING,
  tong_chi_phi STRING,
  ty_le_bhyt STRING,
  bhyt_chi_tra STRING,
  benh_nhan_chi_tra STRING
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES ('separatorChar' = ',', 'quoteChar' = '"', 'escapeChar' = '\\')
STORED AS TEXTFILE
LOCATION '/data/medical/raw/${hivevar:ten_csdl}/nhap_vien'
TBLPROPERTIES ('skip.header.line.count' = '1');

CREATE TABLE IF NOT EXISTS nhap_vien (
  ma_luot_kham STRING,
  ma_benh_nhan STRING,
  ma_bac_si STRING,
  khoa STRING,
  loai_kham STRING,
  thoi_gian_vao TIMESTAMP,
  thoi_gian_ra TIMESTAMP,
  so_ngay_dieu_tri INT,
  ma_icd_chinh STRING,
  ket_qua STRING,
  tien_kham BIGINT,
  tien_giuong BIGINT,
  ten_thu_thuat STRING,
  tien_thu_thuat BIGINT,
  tien_xet_nghiem BIGINT,
  tien_thuoc BIGINT,
  tong_chi_phi BIGINT,
  ty_le_bhyt DOUBLE,
  bhyt_chi_tra BIGINT,
  benh_nhan_chi_tra BIGINT,
  ten_benh_vn STRING
)
PARTITIONED BY (nam INT, thang INT)
STORED AS ORC
TBLPROPERTIES ('orc.compress' = 'SNAPPY');

-- Bảng chan_doan_icd (chẩn đoán ICD): phân vùng theo cột thoi_gian
CREATE EXTERNAL TABLE IF NOT EXISTS stg_chan_doan_icd (
  ma_luot_kham STRING,
  ma_benh_nhan STRING,
  stt STRING,
  ma_icd STRING,
  loai_chan_doan STRING,
  tinh_chat STRING,
  thoi_gian STRING
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES ('separatorChar' = ',', 'quoteChar' = '"', 'escapeChar' = '\\')
STORED AS TEXTFILE
LOCATION '/data/medical/raw/${hivevar:ten_csdl}/chan_doan_icd'
TBLPROPERTIES ('skip.header.line.count' = '1');

CREATE TABLE IF NOT EXISTS chan_doan_icd (
  ma_luot_kham STRING,
  ma_benh_nhan STRING,
  stt INT,
  ma_icd STRING,
  loai_chan_doan STRING,
  tinh_chat STRING,
  thoi_gian TIMESTAMP,
  ten_benh_vn STRING
)
PARTITIONED BY (nam INT, thang INT)
STORED AS ORC
TBLPROPERTIES ('orc.compress' = 'SNAPPY');

-- Bảng don_thuoc (đơn thuốc): phân vùng theo cột ngay_ke
CREATE EXTERNAL TABLE IF NOT EXISTS stg_don_thuoc (
  ma_dong_thuoc STRING,
  ma_luot_kham STRING,
  ma_benh_nhan STRING,
  ma_bac_si STRING,
  ngay_ke STRING,
  ten_thuoc STRING,
  ham_luong STRING,
  duong_dung STRING,
  lieu_dung STRING,
  so_lan_ngay STRING,
  so_ngay STRING,
  so_luong STRING,
  don_vi STRING,
  don_gia STRING,
  thanh_tien STRING
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES ('separatorChar' = ',', 'quoteChar' = '"', 'escapeChar' = '\\')
STORED AS TEXTFILE
LOCATION '/data/medical/raw/${hivevar:ten_csdl}/don_thuoc'
TBLPROPERTIES ('skip.header.line.count' = '1');

CREATE TABLE IF NOT EXISTS don_thuoc (
  ma_dong_thuoc STRING,
  ma_luot_kham STRING,
  ma_benh_nhan STRING,
  ma_bac_si STRING,
  ngay_ke TIMESTAMP,
  ten_thuoc STRING,
  ham_luong STRING,
  duong_dung STRING,
  lieu_dung STRING,
  so_lan_ngay INT,
  so_ngay INT,
  so_luong INT,
  don_vi STRING,
  don_gia BIGINT,
  thanh_tien BIGINT
)
PARTITIONED BY (nam INT, thang INT)
STORED AS ORC
TBLPROPERTIES ('orc.compress' = 'SNAPPY');

-- Bảng xet_nghiem (xét nghiệm): phân vùng theo cột thoi_gian_lay_mau
CREATE EXTERNAL TABLE IF NOT EXISTS stg_xet_nghiem (
  ma_xet_nghiem STRING,
  ma_luot_kham STRING,
  ma_benh_nhan STRING,
  ma_bac_si_chi_dinh STRING,
  thoi_gian_lay_mau STRING,
  ten_xet_nghiem STRING,
  ket_qua STRING,
  don_vi STRING,
  nguong_duoi STRING,
  nguong_tren STRING,
  co_bat_thuong STRING,
  don_gia STRING
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES ('separatorChar' = ',', 'quoteChar' = '"', 'escapeChar' = '\\')
STORED AS TEXTFILE
LOCATION '/data/medical/raw/${hivevar:ten_csdl}/xet_nghiem'
TBLPROPERTIES ('skip.header.line.count' = '1');

CREATE TABLE IF NOT EXISTS xet_nghiem (
  ma_xet_nghiem STRING,
  ma_luot_kham STRING,
  ma_benh_nhan STRING,
  ma_bac_si_chi_dinh STRING,
  thoi_gian_lay_mau TIMESTAMP,
  ten_xet_nghiem STRING,
  ket_qua STRING,
  don_vi STRING,
  nguong_duoi DOUBLE,
  nguong_tren DOUBLE,
  co_bat_thuong STRING,
  don_gia BIGINT
)
PARTITIONED BY (nam INT, thang INT)
STORED AS ORC
TBLPROPERTIES ('orc.compress' = 'SNAPPY');

-- Bảng thanh_toan (hóa đơn): phân vùng theo cột thoi_gian_thanh_toan
CREATE EXTERNAL TABLE IF NOT EXISTS stg_thanh_toan (
  ma_hoa_don STRING,
  ma_luot_kham STRING,
  ma_benh_nhan STRING,
  thoi_gian_thanh_toan STRING,
  loai_kham STRING,
  tong_chi_phi STRING,
  bhyt_chi_tra STRING,
  mien_giam STRING,
  ly_do_mien_giam STRING,
  benh_nhan_phai_tra STRING,
  da_tam_ung STRING,
  so_lan_tam_ung STRING,
  thu_them STRING,
  hoan_tra STRING,
  da_thu STRING,
  con_no STRING,
  hinh_thuc_thanh_toan STRING,
  trang_thai STRING,
  ngay_tat_toan STRING,
  thu_ngan STRING
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES ('separatorChar' = ',', 'quoteChar' = '"', 'escapeChar' = '\\')
STORED AS TEXTFILE
LOCATION '/data/medical/raw/${hivevar:ten_csdl}/thanh_toan'
TBLPROPERTIES ('skip.header.line.count' = '1');

CREATE TABLE IF NOT EXISTS thanh_toan (
  ma_hoa_don STRING,
  ma_luot_kham STRING,
  ma_benh_nhan STRING,
  thoi_gian_thanh_toan TIMESTAMP,
  loai_kham STRING,
  tong_chi_phi BIGINT,
  bhyt_chi_tra BIGINT,
  mien_giam BIGINT,
  ly_do_mien_giam STRING,
  benh_nhan_phai_tra BIGINT,
  da_tam_ung BIGINT,
  so_lan_tam_ung INT,
  thu_them BIGINT,
  hoan_tra BIGINT,
  da_thu BIGINT,
  con_no BIGINT,
  hinh_thuc_thanh_toan STRING,
  trang_thai STRING,
  ngay_tat_toan TIMESTAMP,
  thu_ngan STRING
)
PARTITIONED BY (nam INT, thang INT)
STORED AS ORC
TBLPROPERTIES ('orc.compress' = 'SNAPPY');
