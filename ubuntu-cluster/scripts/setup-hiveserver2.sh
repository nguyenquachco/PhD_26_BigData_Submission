#!/usr/bin/env bash
# =============================================================================
# setup-hiveserver2.sh - Cài đặt nút HIVE: HiveServer2 (+ Hive Metastore trên cùng máy, mặc định),
# dùng Tez làm engine, lưu metadata ở PostgreSQL, dữ liệu ở HDFS.
# Chạy trên Ubuntu trần:   sudo ./setup-hiveserver2.sh [tuỳ chọn]
# Ví dụ:  sudo ./setup-hiveserver2.sh --hostname hiveserver2 --ip 172.30.0.30 \
#                 --master-ip 172.30.0.10 --postgres-ip 172.30.0.20
# Nút này cần có Hadoop (client) để đọc/ghi HDFS và chạy Tez trên YARN của master.
# =============================================================================
set -Eeuo pipefail   # dừng ngay khi có lỗi

# ---- Phiên bản phần mềm ----
: "${JAVA_VERSION:=17}"       # nút Hive cũng cần Java và Hadoop (client + thư viện) để đọc HDFS và chạy Tez trên YARN
: "${HADOOP_VERSION:=3.5.0}"
: "${HIVE_VERSION:=4.1.0}"    # HiveServer2 + Metastore
: "${POSTGRESQL_VERSION:=42.7.4}"   # driver JDBC PostgreSQL
: "${TEZ_VERSION:=0.10.5}"          # Hive 4 chạy truy vấn bằng Tez (không nằm trong danh sách mặc định ban đầu)

ROLE=hiveserver2
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"

HIVE_DB=metastore; HIVE_DB_USER=hive; HIVE_DB_PASSWORD=hive
# Hive Metastore = dịch vụ lưu "danh mục" (tên bảng, cột, vị trí file) vào PostgreSQL. Mặc định chạy CÙNG máy với HiveServer2;
# có thể đặt ở máy khác bằng --metastore-host (khi đó cần --metastore-ip để ghi vào /etc/hosts).
METASTORE_HOST=""; METASTORE_IP=""
role_option() {
  case $1 in
    --metastore-host)   _need_val "$@"; METASTORE_HOST=$2; ROLE_SHIFT=2 ;;
    --metastore-ip)     _need_val "$@"; METASTORE_IP=$2; ROLE_SHIFT=2 ;;
    --hive-db)          _need_val "$@"; HIVE_DB=$2; ROLE_SHIFT=2 ;;
    --hive-db-user)     _need_val "$@"; HIVE_DB_USER=$2; ROLE_SHIFT=2 ;;
    --hive-db-password) _need_val "$@"; HIVE_DB_PASSWORD=$2; ROLE_SHIFT=2 ;;
    *) return 1 ;;
  esac
}
usage() {
  cat <<USAGE
Cài đặt HIVESERVER2 (+ Metastore). Cách dùng: sudo $0 [tuỳ chọn]
  --metastore-host TÊN   máy chạy Metastore (mặc định: chính máy này, chạy cả metastore lẫn HiveServer2)
  --metastore-ip IP      IP của máy metastore khác (nếu --metastore-host là máy khác)
  --hive-db TÊN  --hive-db-user TÊN  --hive-db-password MK   (mặc định metastore / hive / hive)
USAGE
  usage_common
}

require_root "$@"
parse_args "$@"
bootstrap_os
resolve_self_as HIVE_HOST HIVE_IP
METASTORE_HOST=${METASTORE_HOST:-$NODE_HOSTNAME}   # mặc định: metastore ở chính máy này
if [[ $METASTORE_HOST == "$NODE_HOSTNAME" ]]; then
  HIVE_LOCAL_METASTORE=1
else
  HIVE_LOCAL_METASTORE=0
  [[ -z $METASTORE_IP ]] || EXTRA_HOSTS="${EXTRA_HOSTS:+$EXTRA_HOSTS,}$METASTORE_IP=$METASTORE_HOST"
  [[ -n $(lookup_ip "$METASTORE_HOST") ]] || die "Cần --metastore-ip cho máy $METASTORE_HOST."
fi

set_hostname; ensure_hosts; configure_network     # tên máy, /etc/hosts, IP
create_user "$HADOOP_USER" "$HADOOP_PASSWORD"     # user hadoop
setup_sshd; start_sshd; setup_user_ssh "$HADOOP_USER"
install_java; install_hadoop; configure_hadoop    # nút này cũng cần cấu hình Hadoop để biết HDFS/YARN của master
install_hive; install_tez                         # Hive và Tez vào /opt/hive, /opt/tez
# Tez kèm sẵn jar Hadoop (bản cũ hơn) -> xung đột với Hadoop của cụm (IncompatibleClassChangeError).
# Vì tez.use.cluster.hadoop-libs=true nên bỏ các jar hadoop-*.jar của Tez ra khỏi thư mục lib.
# mv -f: chuyển (ghi đè nếu trùng); 2>/dev/null || true: không có file khớp thì bỏ qua, không coi là lỗi.
mkdir -p "$TEZ_HOME/lib-excluded"
mv -f "$TEZ_HOME"/lib/hadoop-*.jar "$TEZ_HOME/lib-excluded/" 2>/dev/null || true
# Hadoop 3.5 đã bỏ commons-collections 3.x mà Tez/Hive vẫn dùng -> lấy bản đi kèm Hive, đẩy cùng thư viện Tez.
cp -f "$HIVE_HOME"/lib/commons-collections-3*.jar "$TEZ_HOME/lib/" 2>/dev/null || true
install_jdbc_driver "$HIVE_HOME/lib"   # driver JDBC PostgreSQL vào thư viện Hive để Metastore nối được CSDL

# Guava của Hive thường cũ hơn của Hadoop 3.3+ -> gây NoSuchMethodError; dùng bản của Hadoop nếu mới hơn.
hg=$(ls "$HADOOP_HOME"/share/hadoop/common/lib/guava-*.jar 2>/dev/null | sort -V | tail -1 || true)
vg=$(ls "$HIVE_HOME"/lib/guava-*.jar 2>/dev/null | sort -V | tail -1 || true)
if [[ -n $hg && -n $vg && $(basename "$hg") != "$(basename "$vg")" ]] &&
   [[ $(printf '%s\n%s\n' "$(basename "$vg")" "$(basename "$hg")" | sort -V | tail -1) == "$(basename "$hg")" ]]; then
  log "Thay $(basename "$vg") của Hive bằng $(basename "$hg") của Hadoop"
  rm -f "$vg"; cp "$hg" "$HIVE_HOME/lib/"
fi

C=$HIVE_HOME/conf          # thư mục cấu hình Hive
opens=$(java_opens)        # các cờ --add-opens cho Java 17 (xem lib/hadoop-conf.sh)
# ---------------------------------------------------------------------------
# hive-site.xml: cấu hình Hive. (Dòng # là chú thích, write_xml bỏ qua; đừng dùng ký hiệu đô-la trong chú thích.)
# ---------------------------------------------------------------------------
write_xml "$C/hive-site.xml" <<XML
# --- Kết nối Metastore tới PostgreSQL (chuẩn JDO/DataNucleus) ---
# ConnectionURL: địa chỉ JDBC tới CSDL metastore trong PostgreSQL (cổng 5432 mặc định).
# ConnectionDriverName: lớp driver JDBC của PostgreSQL (jar đã chép vào thư viện Hive).
# ConnectionUserName / Password: tài khoản riêng của Hive (do setup-postgres.sh tạo).
javax.jdo.option.ConnectionURL=jdbc:postgresql://$POSTGRES_HOST:5432/$HIVE_DB
javax.jdo.option.ConnectionDriverName=org.postgresql.Driver
javax.jdo.option.ConnectionUserName=$HIVE_DB_USER
javax.jdo.option.ConnectionPassword=$HIVE_DB_PASSWORD
# --- Metastore ---
# hive.metastore.uris: địa chỉ dịch vụ Metastore (thrift, cổng 9083) mà HiveServer2 và các client gọi tới.
hive.metastore.uris=thrift://$METASTORE_HOST:9083
# hive.metastore.warehouse.dir: thư mục trên HDFS chứa dữ liệu bảng quản lý (managed tables).
hive.metastore.warehouse.dir=/user/hive/warehouse
# event.db.notification.api.auth=false: tắt kiểm tra quyền khi lấy thông báo sự kiện; tránh lỗi quyền khi HiveServer2
#   gọi Metastore bằng user không phải superuser trong môi trường học tập không bật bảo mật.
hive.metastore.event.db.notification.api.auth=false
# --- HiveServer2 (cổng JDBC cho beeline/Superset) ---
# bind.host=0.0.0.0 lắng nghe mọi card mạng; thrift.port=10000 là cổng JDBC chuẩn; webui.port=10002 giao diện web.
hive.server2.thrift.bind.host=0.0.0.0
hive.server2.thrift.port=10000
hive.server2.webui.host=0.0.0.0
hive.server2.webui.port=10002
# authentication=NONE: không bắt đăng nhập (chỉ phù hợp mạng nội bộ học tập; thật sự nên dùng LDAP/Kerberos).
hive.server2.authentication=NONE
# enable.doAs=false: truy vấn chạy bằng chính user chạy HiveServer2 (hadoop) thay vì mạo danh người kết nối;
#   tránh phải cấp quyền HDFS cho từng người dùng và lỗi quyền thư mục scratch.
hive.server2.enable.doAs=false
# --- Engine thực thi ---
# execution.engine=tez: dùng Tez (đồ thị công việc DAG, nhanh hơn MapReduce); Hive 4 đã bỏ hỗ trợ MapReduce.
hive.execution.engine=tez
# tez.container.size=1024 (MB): RAM mỗi container Tez; java.opts -Xmx768m: heap Java ~75% container,
#   phần còn lại cho bộ nhớ ngoài heap để YARN không giết container. Kèm cờ --add-opens cho Java 17.
hive.tez.container.size=1024
hive.tez.java.opts=-Xmx768m $opens
# exec.scratchdir: thư mục tạm trên HDFS cho kết quả trung gian của truy vấn (đã tạo ở start-hiveserver2.sh).
hive.exec.scratchdir=/tmp/hive
XML
# ---------------------------------------------------------------------------
# tez-site.xml: cấu hình Tez.
# ---------------------------------------------------------------------------
write_xml "$C/tez-site.xml" <<XML
# tez.lib.uris: nơi trên HDFS chứa thư viện Tez để mọi container tải về (start-hiveserver2.sh đẩy lên /apps/tez).
#   Nhờ vậy không cần cài Tez trên từng worker.
tez.lib.uris=hdfs://$MASTER_HOST:9000/apps/tez,hdfs://$MASTER_HOST:9000/apps/tez/lib
# tez.use.cluster.hadoop-libs=true: dùng thư viện Hadoop có sẵn trên các nút thay vì gói kèm theo Tez (tránh xung đột phiên bản).
tez.use.cluster.hadoop-libs=true
# tez.cluster.additional.classpath.prefix: thêm các jar MapReduce vào classpath container Tez (Tez cần một số lớp của MapReduce, vd. JobConf).
tez.cluster.additional.classpath.prefix=$HADOOP_HOME/share/hadoop/mapreduce/*:$HADOOP_HOME/share/hadoop/mapreduce/lib/*
# RAM (MB) cho Tez ApplicationMaster và mỗi task; heap -Xmx768m và cờ --add-opens như giải thích ở hive-site.
tez.am.resource.memory.mb=1024
tez.task.resource.memory.mb=1024
tez.am.launch.cmd-opts=-Xmx768m $opens
tez.task.launch.cmd-opts=-Xmx768m $opens
# tez.staging-dir: thư mục tạm trên HDFS cho từng người dùng (dấu thoát để giữ nguyên biến user.name cho Tez tự thay).
tez.staging-dir=/tmp/\${user.name}/staging
XML
# hive-env.sh: biến môi trường cho các lệnh hive/beeline.
#   JAVA_HOME, HADOOP_HOME, HADOOP_CONF_DIR, HIVE_CONF_DIR, TEZ_HOME, TEZ_CONF_DIR: chỉ cho Hive biết các thành phần ở đâu;
#   HADOOP_HEAPSIZE=1024: heap tối đa 1 GB cho tiến trình Hive (đủ cho cụm nhỏ);
#   HADOOP_CLASSPATH: thêm jar Tez và thư mục cấu hình vào classpath;
#   HADOOP_OPTS: thêm cờ --add-opens cho Java 17.
cat >"$C/hive-env.sh" <<ENVSH
export JAVA_HOME=$JAVA_HOME
export HADOOP_HOME=$HADOOP_HOME
export HADOOP_CONF_DIR=$HADOOP_CONF_DIR
export HIVE_CONF_DIR=$C
export TEZ_HOME=$TEZ_HOME
export TEZ_CONF_DIR=$C
export HADOOP_HEAPSIZE=1024
export HADOOP_CLASSPATH=\$TEZ_HOME/*:\$TEZ_HOME/lib/*:$C:\${HADOOP_CLASSPATH:-}
export HADOOP_OPTS="\${HADOOP_OPTS:-} $opens"
ENVSH
chmod 640 "$C/hive-site.xml"   # file chứa mật khẩu CSDL: chủ đọc/ghi, nhóm chỉ đọc, người khác không có quyền
chown -R "$HADOOP_USER:$HADOOP_USER" "$INSTALL_ROOT"/apache-hive-* "$INSTALL_ROOT"/apache-tez-* 2>/dev/null || true

# Mật khẩu và tên CSDL cất vào file secrets (chỉ root đọc), start-hiveserver2.sh dùng lại.
save_secret HIVE_DB_PASSWORD "$HIVE_DB_PASSWORD"
save_secret HIVE_DB "$HIVE_DB"
save_secret HIVE_DB_USER "$HIVE_DB_USER"
save_env
log "Xong. Bước tiếp theo (sau khi master, worker, postgres đã chạy):  sudo ./start-hiveserver2.sh"
