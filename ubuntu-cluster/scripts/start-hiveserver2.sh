#!/usr/bin/env bash
# =============================================================================
# start-hiveserver2.sh - Khởi chạy Hive Metastore (nếu đặt cùng máy) và HiveServer2.
# Cách dùng:  sudo ./start-hiveserver2.sh [start|stop|status|restart] [--wait-timeout GIÂY]
# Lần chạy đầu script sẽ: chờ Postgres và HDFS, tạo thư mục HDFS, đẩy thư viện Tez lên /apps/tez,
# khởi tạo schema metastore trong Postgres.
# =============================================================================
set -Eeuo pipefail   # dừng ngay khi có lỗi
ROLE=hiveserver2
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"

WAIT=240   # thời gian chờ tối đa (giây) cho mỗi bước; HiveServer2 khởi động chậm (1-2 phút) nên đặt rộng rãi
role_option() { case $1 in --wait-timeout) _need_val "$@"; WAIT=$2; ROLE_SHIFT=2 ;; *) return 1 ;; esac; }
usage() { echo "Khởi chạy HIVESERVER2. Cách dùng: sudo $0 [start|stop|status|restart] [--wait-timeout GIÂY]"; usage_common; }

require_root "$@"
load_env
parse_args "$@"
ACTION=${ACTION:-start}
# Regex nhận diện tiến trình theo tên lớp Java chính (Metastore và HiveServer2):
RE_MS='org.apache.hadoop.hive.metastore.HiveMetaStore'
RE_HS2='org.apache.hive.service.server.HiveServer2'
[[ -d ${HIVE_HOME:-} ]] || die "Chưa cài Hive. Hãy chạy setup-hiveserver2.sh trước."
LOGD=$LOG_ROOT/hive

# start_bg TÊN LỆNH...: chạy LỆNH ở chế độ nền bằng user hadoop, log ra $LOGD/TÊN.log
#   setsid     tạo phiên (session) mới, tách tiến trình khỏi terminal để không bị tắt khi đóng cửa sổ/thoát shell;
#   nohup      bỏ qua tín hiệu SIGHUP (hangup);
#   >file 2>&1 ghi stdout và stderr vào file log;  </dev/null  không đọc stdin;  &  chạy nền.
start_bg() {
  local name=$1; shift
  run_as "$HADOOP_USER" "setsid nohup $* >$LOGD/$name.log 2>&1 </dev/null &"
}

do_action() {
  case $ACTION in
    start)
      prepare_start
      # Thứ tự khởi động bắt buộc: PostgreSQL -> HDFS (NameNode + DataNode) -> Metastore -> HiveServer2.
      if [[ ${HIVE_LOCAL_METASTORE:-1} == 1 ]]; then
        log "Chờ PostgreSQL $POSTGRES_HOST:5432 ..."
        wait_tcp "$POSTGRES_HOST" 5432 "$WAIT" || die "Không kết nối được PostgreSQL. Hãy chạy start-postgres.sh trước."
      fi
      log "Chờ HDFS $MASTER_HOST:9000 và ít nhất 1 DataNode ..."
      wait_tcp "$MASTER_HOST" 9000 "$WAIT" || die "Không kết nối được HDFS. Hãy chạy start-master.sh trước."
      for ((i = 0; i < WAIT; i += 5)); do
        [[ $(hdfs_live_datanodes) =~ ^[1-9] ]] && break
        sleep 5
      done
      [[ $(hdfs_live_datanodes) =~ ^[1-9] ]] || die "Chưa có DataNode nào hoạt động. Hãy chạy start-worker.sh trên các worker."
      if [[ ${HIVE_LOCAL_METASTORE:-1} == 1 ]]; then
        log "Chuẩn bị HDFS cho Hive và Tez..."
        # Tạo thư mục HDFS: /tmp/hive (scratch), /user/hive/warehouse (dữ liệu bảng), /apps/tez/lib (thư viện Tez).
        #   -mkdir -p tạo cả thư mục cha, không lỗi nếu có rồi;  chmod 1777 /tmp: ai cũng ghi, chỉ chủ xoá file của mình (sticky);
        #   chmod 775 warehouse: chủ và nhóm đọc/ghi/vào, người khác chỉ đọc/vào.
        run_as "$HADOOP_USER" "hdfs dfs -mkdir -p /tmp/hive /user/hive/warehouse /apps/tez/lib && hdfs dfs -chmod 1777 /tmp /tmp/hive && hdfs dfs -chmod 775 /user/hive/warehouse"
        # Chỉ đẩy thư viện Tez lên HDFS MỘT lần cho mỗi phiên bản: dùng file đánh dấu .uploaded-<phiên_bản> (touchz tạo file rỗng).
        #   dfs -test -e kiểm tra tồn tại;  dfs -put -f chép từ đĩa cục bộ lên HDFS (-f ghi đè).
        if ! run_as "$HADOOP_USER" "hdfs dfs -test -e /apps/tez/.uploaded-$TEZ_VERSION"; then
          log "Đẩy thư viện Tez $TEZ_VERSION lên HDFS (/apps/tez)..."
          run_as "$HADOOP_USER" "hdfs dfs -put -f $TEZ_HOME/*.jar /apps/tez/ && hdfs dfs -put -f $TEZ_HOME/lib/*.jar /apps/tez/lib/ && hdfs dfs -touchz /apps/tez/.uploaded-$TEZ_VERSION"
        fi
        # schematool: công cụ quản lý schema của Metastore. -info kiểm tra schema đã có chưa;
        # chưa có thì -initSchema tạo các bảng trong CSDL metastore (-dbType postgres chọn loại CSDL).
        if ! run_as "$HADOOP_USER" "schematool -dbType postgres -info" >/dev/null 2>&1; then
          log "Khởi tạo schema Hive Metastore trong PostgreSQL..."
          run_as "$HADOOP_USER" "schematool -dbType postgres -initSchema"
        fi
        if is_running "$RE_MS"; then
          log "Metastore đã chạy sẵn"
        else
          log "Khởi động Hive Metastore (cổng 9083)"
          start_bg metastore "hive --service metastore"
        fi
      fi
      # Chờ Metastore (cổng 9083) mở; sau đó mới bật HiveServer2 vì nó cần gọi Metastore ngay khi khởi động.
      wait_tcp "${METASTORE_HOST:-localhost}" 9083 "$WAIT" || die "Không kết nối được Metastore ${METASTORE_HOST:-localhost}:9083 (xem $LOGD/metastore.log)"
      if is_running "$RE_HS2"; then
        log "HiveServer2 đã chạy sẵn"
      else
        log "Khởi động HiveServer2 (cổng 10000, có thể mất 1-2 phút)"
        start_bg hiveserver2 "hive --service hiveserver2"
      fi
      wait_tcp localhost 10000 "$WAIT" || die "HiveServer2 chưa mở cổng 10000 (xem $LOGD/hiveserver2.log)"
      # Cổng mở không có nghĩa là đã sẵn sàng: thử mở phiên thật bằng beeline cho đến khi thành công.
      #   beeline -u URL_JDBC  kết nối;  -n USER  tên người dùng;  --silent=true  bớt thông báo;  -e 'câu lệnh'  chạy rồi thoát.
      log "Chờ HiveServer2 nhận phiên làm việc..."
      ready=0
      for ((i = 0; i < WAIT; i += 5)); do
        if run_as "$HADOOP_USER" "beeline -u jdbc:hive2://localhost:10000 -n $HADOOP_USER --silent=true -e 'show databases'" >/dev/null 2>&1; then ready=1; break; fi
        sleep 5
      done
      [[ $ready == 1 ]] || die "HiveServer2 mở cổng nhưng chưa nhận phiên (xem $LOGD/hiveserver2.log)"
      log "HiveServer2 sẵn sàng: jdbc:hive2://${NODE_HOSTNAME:-localhost}:10000  |  Web UI: http://${NODE_HOSTNAME:-localhost}:10002"
      log "Thử: su - $HADOOP_USER -c \"beeline -u jdbc:hive2://localhost:10000 -n $HADOOP_USER -e 'show databases;'\""
      ;;
    stop)   # tắt HiveServer2 trước (nó phụ thuộc Metastore), rồi mới tới Metastore
      stop_proc "$RE_HS2" HiveServer2
      stop_proc "$RE_MS" "Hive Metastore"
      ;;
    status)
      proc_status HiveMetastore "$RE_MS"
      proc_status HiveServer2 "$RE_HS2"
      ;;
  esac
}
# restart = stop, nghỉ 3 giây cho tiến trình cũ thoát hẳn, rồi start
if [[ $ACTION == restart ]]; then ACTION=stop; do_action; sleep 3; ACTION=start; do_action; else do_action; fi
