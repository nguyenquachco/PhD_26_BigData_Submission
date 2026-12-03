#!/usr/bin/env bash
# build.sh - Biên dịch IcdVn.java, chạy test và đóng gói icd-udf.jar (kèm icd10_vi.csv bên trong jar).
# Chạy trên máy có JDK và thư viện Hive/Hadoop (máy hiveserver2 của cụm). Cách dùng:  bash build.sh [đường dẫn icd10_vi.csv]

# Dừng script ngay khi một lệnh bị lỗi (ví dụ lỗi biên dịch hoặc test sai) để không đóng gói jar hỏng.
set -e

# Chuyển vào thư mục chứa script này, để các đường dẫn tương đối bên dưới đúng dù gọi script từ đâu.
# $0 là đường dẫn của script, dirname lấy phần thư mục.
cd "$(dirname "$0")"

# Đường dẫn file icd10_vi.csv: lấy từ tham số thứ nhất ($1), nếu không truyền thì dùng ../icd10_vi.csv (thư mục dự án).
CSV="${1:-../icd10_vi.csv}"

# Thư mục chứa các công cụ Java (javac để biên dịch, java để chạy, jar để đóng gói).
JAVA=/opt/java/bin

# Classpath = danh sách các file .jar mà code của ta cần khi biên dịch (cách nhau bằng dấu hai chấm):
#  - hive-exec: chứa class UDF của Hive
#  - hadoop-common: chứa class Text của Hadoop
CP=/opt/hive/lib/hive-exec-4.1.0.jar:/opt/hadoop/share/hadoop/common/hadoop-common-3.5.0.jar

# Các thư viện phụ trợ mà class Text của Hadoop cần khi CHẠY (chỉ dùng cho bước chạy test, dấu * là mọi file .jar trong thư mục).
LIB="/opt/hadoop/share/hadoop/common/lib/*"

# Xóa thư mục kết quả cũ (nếu có) rồi tạo thư mục out trống để chứa file đã biên dịch.
rm -rf out && mkdir out

# Chép file CSV vào out/ để lát nữa đóng gói vào jar và để test đọc được (class tìm file này ngay trong classpath).
cp "$CSV" out/icd10_vi.csv

# Biên dịch hai file .java thành file .class (mã chạy trên máy ảo Java).
#  -encoding UTF-8: đọc file nguồn theo UTF-8 vì có chú thích và chuỗi tiếng Việt
#  -cp "$CP": các jar cần để biên dịch
#  -d out: ghi file .class vào thư mục out
$JAVA/javac -encoding UTF-8 -cp "$CP" -d out IcdVn.java IcdVnTest.java

# Chạy chương trình test IcdVnTest (hàm main của nó). Thoát với mã khác 0 nếu có lỗi nên set -e sẽ dừng script ở đây.
#  -Dfile.encoding=UTF-8: đặt UTF-8 để in tiếng Việt đúng
#  -cp "out:$CP:$LIB": nơi tìm class khi chạy gồm thư mục out (class của ta và icd10_vi.csv) và các jar của Hive/Hadoop
$JAVA/java -Dfile.encoding=UTF-8 -cp "out:$CP:$LIB" IcdVnTest

# Đóng gói thành icd-udf.jar (jar là file nén kiểu zip chứa các file .class và tài nguyên).
#  c: tạo jar mới, f: ghi ra file có tên cho trước ngay sau đó (icd-udf.jar)
#  -C out <tên file>: chuyển vào thư mục out rồi thêm file đó vào jar
# Jar chỉ gồm IcdVn.class và icd10_vi.csv, không gồm class test.
$JAVA/jar cf icd-udf.jar -C out IcdVn.class -C out icd10_vi.csv

echo "Đã tạo $(pwd)/icd-udf.jar"
