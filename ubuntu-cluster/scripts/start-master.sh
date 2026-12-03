#!/usr/bin/env bash
# =============================================================================
# start-master.sh - Khởi chạy các dịch vụ của MASTER: NameNode, ResourceManager, JobHistory.
# Cách dùng:  sudo ./start-master.sh [start|stop|status|restart] [tuỳ chọn]
#   --no-ssh-setup    không tạo SSH không mật khẩu tới các worker
#   --cluster-id ID   clusterId khi format HDFS lần đầu (mặc định: hadoop-cluster)
# Lần đầu (thư mục NameNode còn trống) script tự format HDFS.
# =============================================================================
set -Eeuo pipefail   # dừng ngay khi có lỗi (xem giải thích ở setup-master.sh)
ROLE=master
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"

SSH_SETUP=1; CLUSTER_ID=hadoop-cluster   # clusterId: định danh cụm HDFS, DataNode chỉ nhận vào cụm cùng clusterId
role_option() {
  case $1 in
    --no-ssh-setup) SSH_SETUP=0; ROLE_SHIFT=1 ;;
    --cluster-id)   _need_val "$@"; CLUSTER_ID=$2; ROLE_SHIFT=2 ;;
    *) return 1 ;;
  esac
}
usage() { echo "Khởi chạy MASTER. Cách dùng: sudo $0 [start|stop|status|restart] [--no-ssh-setup] [--cluster-id ID]"; usage_common; }

require_root "$@"
load_env             # nạp cấu hình đã lưu lúc setup (đường dẫn Hadoop, danh sách worker...) TRƯỚC khi đọc tham số
parse_args "$@"      # tham số dòng lệnh (nếu có) ghi đè giá trị đã lưu
ACTION=${ACTION:-start}   # không nêu hành động thì mặc định là start
# Các regex nhận diện tiến trình qua tên lớp Java chính (pgrep -f so khớp với dòng lệnh đầy đủ):
RE_NN='org.apache.hadoop.hdfs.server.namenode.NameNode'
RE_RM='org.apache.hadoop.yarn.server.resourcemanager.ResourceManager'
RE_JH='org.apache.hadoop.mapreduce.v2.hs.JobHistoryServer'
[[ -d ${HADOOP_HOME:-} ]] || die "Chưa cài Hadoop. Hãy chạy setup-master.sh trước."

# do_action: thực hiện hành động ACTION; tách thành hàm để restart gọi được hai lần (stop rồi start).
do_action() {
case $ACTION in
  start)
    prepare_start
    # Thư mục nn/current chỉ có sau khi format => chưa có nghĩa là HDFS chưa khởi tạo. TUYỆT ĐỐI không format lại
    # khi đã có dữ liệu (sẽ xoá sạch metadata).
    if [[ ! -d $DATA_ROOT/nn/current ]]; then
      log "Format HDFS lần đầu (clusterId=$CLUSTER_ID)"
      # hdfs namenode -format: tạo cấu trúc metadata ban đầu cho NameNode.
      #   -force          không hỏi xác nhận nếu thư mục đã tồn tại;
      #   -nonInteractive không dùng hộp thoại hỏi đáp (chạy tự động);
      #   -clusterId ID   đặt tên định danh cụm (mặc định hadoop-cluster) để mọi lần format cho cùng một ID.
      run_as "$HADOOP_USER" "hdfs namenode -format -force -nonInteractive -clusterId $CLUSTER_ID"
    fi
    hadoop_daemon start hdfs namenode "$RE_NN"      # NameNode: quản lý metadata HDFS
    wait_tcp localhost 9000 90      # chờ tối đa 90 giây cho cổng RPC 9000 mở rồi mới bật dịch vụ phụ thuộc || die "NameNode không mở cổng 9000 (xem $LOG_ROOT/hadoop)."
    hadoop_daemon start yarn resourcemanager "$RE_RM"   # ResourceManager: cấp phát tài nguyên cho job
    hadoop_daemon start mapred historyserver "$RE_JH"   # JobHistory: lưu/hiển thị lịch sử job đã chạy
    log "Tạo thư mục HDFS cơ bản..."
    # dfsadmin -safemode wait : chờ NameNode thoát "chế độ an toàn" (lúc mới bật, chỉ cho đọc). Bọc `timeout 60` vì khi khởi động lại
    # mà các DataNode chưa lên, NameNode ở safemode mãi và lệnh sẽ treo; hết 60 giây thì bỏ qua (mkdir sau đó có thể cảnh báo, chạy lại start-master.sh sau);
    # dfs -mkdir -p /tmp /user/hadoop : tạo /tmp và thư mục home của user hadoop (-p: tạo cả thư mục cha, không lỗi nếu có sẵn);
    # dfs -chmod 1777 /tmp : mọi người đều ghi được, bit "1" (sticky) chỉ cho chủ file xoá file của mình - giống /tmp của Linux.
    run_as "$HADOOP_USER" "timeout 60 hdfs dfsadmin -safemode wait >/dev/null 2>&1; hdfs dfs -mkdir -p /tmp /user/$HADOOP_USER && hdfs dfs -chmod 1777 /tmp" || warn "Chưa tạo được thư mục HDFS (thử lại sau)."
    # Trao đổi khoá SSH tới các worker (master dùng SSH điều khiển các nút). Worker chưa lên thì chỉ cảnh báo, chạy lại sau.
    if [[ $SSH_SETUP == 1 ]]; then
      bash "$COMMON_DIR/setup-ssh.sh" --peers "$MASTER_HOST,$(worker_names | paste -sd, -)" || warn "Chưa thiết lập xong SSH (chạy lại ./setup-ssh.sh khi các worker đã lên)."
    fi
    log "Web: HDFS http://$MASTER_HOST:9870 | YARN http://$MASTER_HOST:8088 | JobHistory http://$MASTER_HOST:19888"
    log "Kiểm tra worker:  su - $HADOOP_USER -c 'hdfs dfsadmin -report | head -20; yarn node -list'"
    ;;
  stop)   # tắt theo thứ tự ngược với lúc bật: dịch vụ phụ thuộc trước, NameNode sau cùng
    prepare_start
    hadoop_daemon stop mapred historyserver "$RE_JH"
    hadoop_daemon stop yarn resourcemanager "$RE_RM"
    hadoop_daemon stop hdfs namenode "$RE_NN"
    ;;
  status)
    proc_status NameNode "$RE_NN"; proc_status ResourceManager "$RE_RM"; proc_status JobHistoryServer "$RE_JH"
    log "DataNode đang sống: $(hdfs_live_datanodes)"
    ;;
esac
}
# restart = stop rồi start. Gọi do_action hai lần với ACTION khác nhau.
if [[ $ACTION == restart ]]; then ACTION=stop; do_action; ACTION=start; do_action; else do_action; fi
