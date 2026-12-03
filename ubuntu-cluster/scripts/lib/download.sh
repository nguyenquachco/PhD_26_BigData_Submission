# shellcheck shell=bash disable=SC2034,SC2154
# =============================================================================
# lib/download.sh - Tìm bộ cài trong downloads/, không có thì tải về; giải nén; cài từng phần mềm.
# Quy tắc chọn phiên bản: (1) --xxx-version nêu rõ => bắt buộc đúng bản đó;
#                         (2) không nêu => dùng bộ cài đang có trong downloads/ (đọc phiên bản từ tên file);
#                         (3) không có gì trong downloads/ => tải bản mặc định khai báo ở đầu script vai trò.
# =============================================================================

# list_local THƯ_MỤC GLOB [REGEX_LOẠI_TRỪ]: in đường dẫn các file khớp GLOB, sắp theo phiên bản tăng dần
# (bản mới nhất ở CUỐI nên get_installer chọn bản mới nhất).
#   nullglob   : glob không khớp gì thì ra rỗng (thay vì giữ nguyên chuỗi glob);
#   nocaseglob : không phân biệt hoa/thường;
#   sort -V    : sắp xếp theo "số phiên bản" (3.10 > 3.9), khác với sắp theo chữ cái.
#   REGEX_LOẠI_TRỪ: bỏ các file có tên khớp (vd. bản "src" mã nguồn, "site" tài liệu).
list_local() {
  local dir=$1 glob=$2 ex=${3:-} f
  shopt -s nullglob nocaseglob
  for f in "$dir"/$glob; do
    [[ -n $ex && ${f##*/} =~ $ex ]] && continue
    printf '%s\n' "$f"
  done | sort -V
  shopt -u nullglob nocaseglob
}

# download URL ĐÍCH: tải về file tạm *.part rồi mới đổi tên, để file dở dang không bị nhầm là file hoàn chỉnh.
#   curl -f  lỗi HTTP (404, 500...) thì trả mã lỗi thay vì lưu trang lỗi;
#   curl -L  đi theo chuyển hướng (redirect);
#   --retry 3  thử lại tối đa 3 lần khi lỗi tạm thời;
#   --connect-timeout 20  tối đa 20 giây để kết nối, tránh treo mãi;
#   -o  ghi ra file.
download() { # url đích
  local url=$1 dest=$2
  mkdir -p "$(dirname "$dest")"
  curl -fL --retry 3 --connect-timeout 20 -o "$dest.part" "$url" && mv -f "$dest.part" "$dest"
}

# archive_ok FILE: kiểm tra bộ cài không hỏng. Với .tar/.tar.gz/.tgz thử liệt kê nội dung (`tar -tf`) -
# nếu tải dở hoặc hỏng sẽ lỗi; với .jar chỉ cần file không rỗng (-s).
archive_ok() { case $1 in *.tar.gz|*.tgz|*.tar) tar -tf "$1" >/dev/null 2>&1 ;; *) [[ -s $1 ]] ;; esac; }

# get_installer TIỀN_TỐ GLOB LOẠI_TRỪ LỆNH_SED TÊN_FILE_ĐÍCH URL...
#  - TIỀN_TỐ  : HADOOP -> dùng biến HADOOP_VERSION và HADOOP_VERSION_EXPLICIT
#  - GLOB     : mẫu tên file bộ cài tìm trong downloads/ (vd. 'hadoop-*.tar.gz')
#  - LOẠI_TRỪ : regex tên file cần bỏ qua
#  - LỆNH_SED : biểu thức `s/.../\1/p` lấy PHIÊN BẢN từ tên file (vd. hadoop-3.5.0.tar.gz -> 3.5.0)
#  - TÊN_FILE_ĐÍCH và URL: mẫu, trong đó @VERSION@ @SUFFIX@ @JARCH@ được thay bằng giá trị thật;
#    URL được thử lần lượt (mirror nhanh -> mirror chính -> kho lưu trữ), cái nào được thì dùng.
# Kết quả: biến INSTALLER_FILE = đường dẫn bộ cài; cập nhật ${TIỀN_TỐ}_VERSION theo bộ cài tìm thấy.
#   `${!vvar}` = giá trị của biến mà TÊN nằm trong vvar (tham chiếu gián tiếp);
#   `printf -v "$vvar"` gán giá trị vào biến có tên đó.
get_installer() {
  local prefix=$1 glob=$2 ex=$3 sedexpr=$4 fname_t=$5; shift 5
  local vvar="${prefix}_VERSION" evar="${prefix}_VERSION_EXPLICIT"
  local want="${!vvar}" explicit="${!evar:-0}" f found="" det
  mkdir -p "$DOWNLOADS_DIR"
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    # Nếu người dùng nêu rõ phiên bản thì bỏ qua file không chứa đúng số phiên bản đó trong tên.
    [[ $explicit == 1 && ${f##*/} != *"$want"* ]] && continue
    archive_ok "$f" || { warn "Bỏ qua file hỏng: $f"; continue; }
    found=$f                                   # vì danh sách sắp tăng dần, file cuối cùng hợp lệ = bản mới nhất
  done < <(list_local "$DOWNLOADS_DIR" "$glob" "$ex")
  if [[ -n $found ]]; then
    det=$(sed -nE "$sedexpr" <<<"${found##*/}" | head -1) || true   # sed -n -E: chỉ in dòng khớp, regex mở rộng
    if [[ -n $det ]]; then printf -v "$vvar" '%s' "$det"; fi
    INSTALLER_FILE=$found
    log "Dùng bộ cài có sẵn: $found (phiên bản ${!vvar})"
    return 0
  fi
  # Không có sẵn: tải về downloads/ (lần sau chạy lại sẽ dùng luôn, không tải nữa).
  local dest url_t url
  dest="$DOWNLOADS_DIR/${fname_t//@VERSION@/$want}"; dest=${dest//@JARCH@/$JARCH}; dest=${dest//@SUFFIX@/$ARCH_SUFFIX}
  for url_t in "$@"; do
    url=${url_t//@VERSION@/$want}; url=${url//@JARCH@/$JARCH}; url=${url//@SUFFIX@/$ARCH_SUFFIX}
    log "Không có trong downloads; tải $url"
    if download "$url" "$dest" && archive_ok "$dest"; then
      INSTALLER_FILE=$dest; return 0
    fi
    warn "Tải thất bại: $url"; rm -f "$dest" "$dest.part"
  done
  return 1
}

# install_archive FILE TÊN_LIÊN_KẾT: giải nén vào INSTALL_ROOT và tạo symlink INSTALL_ROOT/TÊN_LIÊN_KẾT
# trỏ tới thư mục vừa giải nén (vd. /opt/hadoop -> /opt/hadoop-3.5.0). Nhờ symlink, cấu hình chỉ cần
# nhớ đường dẫn cố định /opt/hadoop; nâng cấp phiên bản chỉ cần đổi symlink.
#   tar -tf  liệt kê nội dung; awk lấy tên thư mục cấp 1 (thư mục gốc trong gói) của dòng đầu;
#   tar -xf  giải nén;  -C  đổi sang thư mục đích trước khi giải nén;
#   ln -sfn  tạo symlink: -s mềm, -f ghi đè cái cũ, -n không đi vào thư mục đích nếu liên kết cũ trỏ tới thư mục.
install_archive() {
  local file=$1 link=$2 top
  top=$(tar -tf "$file" 2>/dev/null | awk -F/ 'NR==1{print $1}' ) || true
  [[ -n $top && $top != . ]] || die "Không đọc được cấu trúc $file"
  mkdir -p "$INSTALL_ROOT"
  [[ -d $INSTALL_ROOT/$top ]] || { log "Giải nén $file -> $INSTALL_ROOT/$top"; tar -xf "$file" -C "$INSTALL_ROOT"; }
  ln -sfn "$INSTALL_ROOT/$top" "$INSTALL_ROOT/$link"
}

# install_java: cài JDK. Thử bộ cài ở downloads/ hoặc tải từ Eclipse Adoptium (Temurin - bản OpenJDK phổ biến,
# miễn phí). API "latest/<ver>/ga/linux/<arch>/jdk/hotspot/normal/eclipse" luôn trả bản phát hành ổn định (GA) mới nhất
# của phiên bản chính đó. Nếu thất bại thì dùng gói openjdk-N-jdk-headless của Ubuntu (headless = không cần giao diện đồ hoạ).
# Mặc định Java 17: Hadoop 3.5 và Hive 4 hỗ trợ tốt bản LTS này.
install_java() {
  local sed='s/^.*(OpenJDK|jdk-?)([0-9]+).*$/\2/Ip'
  if get_installer JAVA '*jdk*.tar.gz' 'src|sources|jre|alpine|windows|mac' "$sed" \
       'OpenJDK@VERSION@U-jdk_@JARCH@_linux_hotspot_latest.tar.gz' \
       'https://api.adoptium.net/v3/binary/latest/@VERSION@/ga/linux/@JARCH@/jdk/hotspot/normal/eclipse'; then
    install_archive "$INSTALLER_FILE" java
    JAVA_HOME=$INSTALL_ROOT/java
  else
    warn "Không tải được JDK từ trang chủ; dùng gói openjdk-${JAVA_VERSION}-jdk-headless của Ubuntu."
    apt_install "openjdk-${JAVA_VERSION}-jdk-headless"
    JAVA_HOME=/usr/lib/jvm/java-${JAVA_VERSION}-openjdk-${ARCH_DEB}
  fi
  [[ -x $JAVA_HOME/bin/java ]] || die "Không tìm thấy $JAVA_HOME/bin/java"
  export JAVA_HOME; log "Java: $("$JAVA_HOME/bin/java" -version 2>&1 | head -1)"
}

# install_hadoop: cài Hadoop. Bộ cài bản x86 là hadoop-X.tar.gz, bản ARM là hadoop-X-aarch64.tar.gz.
# Loại trừ "src" (mã nguồn) và "site" (tài liệu). URL thử theo thứ tự: dlcdn.apache.org (CDN nhanh, chỉ giữ bản mới),
# downloads.apache.org (mirror chính), archive.apache.org (kho lưu trữ mọi bản cũ).
install_hadoop() {
  local glob='hadoop-*.tar.gz' ex='src|site|aarch64'
  [[ $ARCH_SUFFIX == -aarch64 ]] && { glob='hadoop-*-aarch64.tar.gz'; ex='src|site'; }
  get_installer HADOOP "$glob" "$ex" 's/^hadoop-([0-9]+\.[0-9]+\.[0-9]+).*$/\1/p' \
    'hadoop-@VERSION@@SUFFIX@.tar.gz' \
    'https://dlcdn.apache.org/hadoop/common/hadoop-@VERSION@/hadoop-@VERSION@@SUFFIX@.tar.gz' \
    'https://downloads.apache.org/hadoop/common/hadoop-@VERSION@/hadoop-@VERSION@@SUFFIX@.tar.gz' \
    'https://archive.apache.org/dist/hadoop/common/hadoop-@VERSION@/hadoop-@VERSION@@SUFFIX@.tar.gz' \
    || die "Không có bộ cài Hadoop $HADOOP_VERSION (đặt file hadoop-*.tar.gz vào $DOWNLOADS_DIR)."
  install_archive "$INSTALLER_FILE" hadoop
  HADOOP_HOME=$INSTALL_ROOT/hadoop; HADOOP_CONF_DIR=$HADOOP_HOME/etc/hadoop
  export HADOOP_HOME HADOOP_CONF_DIR
}

# install_hive: cài Hive (gói apache-hive-X-bin.tar.gz là bản đã biên dịch; "src" là mã nguồn nên loại).
install_hive() {
  get_installer HIVE 'apache-hive-*-bin.tar.gz' 'src' 's/^apache-hive-([0-9.]+)-bin.*$/\1/p' \
    'apache-hive-@VERSION@-bin.tar.gz' \
    'https://dlcdn.apache.org/hive/hive-@VERSION@/apache-hive-@VERSION@-bin.tar.gz' \
    'https://downloads.apache.org/hive/hive-@VERSION@/apache-hive-@VERSION@-bin.tar.gz' \
    'https://archive.apache.org/dist/hive/hive-@VERSION@/apache-hive-@VERSION@-bin.tar.gz' \
    || die "Không có bộ cài Hive $HIVE_VERSION (đặt apache-hive-*-bin.tar.gz vào $DOWNLOADS_DIR)."
  install_archive "$INSTALLER_FILE" hive
  HIVE_HOME=$INSTALL_ROOT/hive; export HIVE_HOME
}

# install_tez: cài Tez - engine thực thi truy vấn Hive (nhanh hơn MapReduce vì dùng đồ thị công việc DAG).
install_tez() {
  get_installer TEZ 'apache-tez-*-bin.tar.gz' 'src' 's/^apache-tez-([0-9.]+)-bin.*$/\1/p' \
    'apache-tez-@VERSION@-bin.tar.gz' \
    'https://dlcdn.apache.org/tez/@VERSION@/apache-tez-@VERSION@-bin.tar.gz' \
    'https://archive.apache.org/dist/tez/@VERSION@/apache-tez-@VERSION@-bin.tar.gz' \
    || die "Không có bộ cài Tez $TEZ_VERSION (đặt apache-tez-*-bin.tar.gz vào $DOWNLOADS_DIR)."
  install_archive "$INSTALLER_FILE" tez
  TEZ_HOME=$INSTALL_ROOT/tez; export TEZ_HOME
}

# install_spark: cài Spark bản "bin-hadoop3" (đã đóng gói sẵn thư viện Hadoop 3 client);
# loại bản "without-hadoop" vì bản đó yêu cầu tự cung cấp classpath Hadoop.
install_spark() {
  get_installer SPARK 'spark-*-bin-hadoop3*.tgz' 'without' 's/^spark-([0-9.]+)-bin.*$/\1/p' \
    'spark-@VERSION@-bin-hadoop3.tgz' \
    'https://dlcdn.apache.org/spark/spark-@VERSION@/spark-@VERSION@-bin-hadoop3.tgz' \
    'https://downloads.apache.org/spark/spark-@VERSION@/spark-@VERSION@-bin-hadoop3.tgz' \
    'https://archive.apache.org/dist/spark/spark-@VERSION@/spark-@VERSION@-bin-hadoop3.tgz' \
    || die "Không có bộ cài Spark $SPARK_VERSION (đặt spark-*-bin-hadoop3.tgz vào $DOWNLOADS_DIR)."
  install_archive "$INSTALLER_FILE" spark
  SPARK_HOME=$INSTALL_ROOT/spark; export SPARK_HOME
}

# install_jdbc_driver THƯ_MỤC_ĐÍCH: chép driver JDBC PostgreSQL (POSTGRESQL_VERSION, vd. 42.7.4) vào THƯ_MỤC_ĐÍCH
# (thường là $HIVE_HOME/lib) để Hive Metastore kết nối được tới PostgreSQL. Là file .jar nên không cần giải nén.
install_jdbc_driver() {
  get_installer POSTGRESQL 'postgresql-*.jar' 'sources|javadoc' 's/^postgresql-([0-9.]+)\.jar$/\1/p' \
    'postgresql-@VERSION@.jar' \
    'https://jdbc.postgresql.org/download/postgresql-@VERSION@.jar' \
    'https://repo1.maven.org/maven2/org/postgresql/postgresql/@VERSION@/postgresql-@VERSION@.jar' \
    || die "Không có driver JDBC PostgreSQL $POSTGRESQL_VERSION (đặt postgresql-*.jar vào $DOWNLOADS_DIR)."
  mkdir -p "$1"; cp -f "$INSTALLER_FILE" "$1/"; chmod 644 "$1/${INSTALLER_FILE##*/}"
}
