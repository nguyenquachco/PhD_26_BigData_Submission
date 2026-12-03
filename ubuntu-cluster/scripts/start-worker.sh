#!/usr/bin/env bash
# =============================================================================
# start-worker.sh - Khởi chạy các dịch vụ của WORKER: DataNode và NodeManager.
# Cách dùng:  sudo ./start-worker.sh [start|stop|status|restart] [tuỳ chọn]
#   --no-ssh-setup   không tạo SSH không mật khẩu từ worker này tới master
# Cần master đã chạy (script chờ tối đa 3 phút cổng master:9000).
# =============================================================================
set -Eeuo pipefail   # dừng ngay khi có lỗi
ROLE=worker
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"

SSH_SETUP=1   # 1 = thiết lập SSH không mật khẩu từ worker tới master sau khi khởi động
role_option() { case $1 in --no-ssh-setup) SSH_SETUP=0; ROLE_SHIFT=1 ;; *) return 1 ;; esac; }
usage() { echo "Khởi chạy WORKER. Cách dùng: sudo $0 [start|stop|status|restart] [--no-ssh-setup]"; usage_common; }

require_root "$@"
load_env             # nạp cấu hình đã lưu bởi setup-worker.sh (tên máy, IP master, đường dẫn Hadoop)
parse_args "$@"
ACTION=${ACTION:-start}
# Regex nhận diện tiến trình theo tên lớp Java chính:
RE_DN='org.apache.hadoop.hdfs.server.datanode.DataNode'
RE_NM='org.apache.hadoop.yarn.server.nodemanager.NodeManager'
[[ -d ${HADOOP_HOME:-} ]] || die "Chưa cài Hadoop. Hãy chạy setup-worker.sh trước."

# do_action: thực hiện ACTION (restart gọi hai lần).
do_action() {
case $ACTION in
  start)
    prepare_start        # ghi lại /etc/hosts (Docker ghi đè khi restart), bật sshd, tạo thư mục dữ liệu
    log "Chờ master $MASTER_HOST:9000 ..."
    # DataNode cần NameNode đã chạy mới đăng ký được; chờ tối đa 180 giây cổng RPC 9000 của master.
    wait_tcp "$MASTER_HOST" 9000 180 || die "Không kết nối được $MASTER_HOST:9000. Hãy chạy start-master.sh trước."
    hadoop_daemon start hdfs datanode "$RE_DN"        # DataNode: lưu các khối dữ liệu HDFS
    hadoop_daemon start yarn nodemanager "$RE_NM"      # NodeManager: chạy các container của job YARN
    if [[ $SSH_SETUP == 1 ]]; then
      bash "$COMMON_DIR/setup-ssh.sh" --peers "$MASTER_HOST" || warn "Chưa thiết lập xong SSH tới master."
    fi
    log "Worker $NODE_HOSTNAME đã chạy. Kiểm tra trên master: yarn node -list"
    ;;
  stop)   # tắt NodeManager (đang chạy job) trước, DataNode sau
    prepare_start
    hadoop_daemon stop yarn nodemanager "$RE_NM"
    hadoop_daemon stop hdfs datanode "$RE_DN"
    ;;
  status) proc_status DataNode "$RE_DN"; proc_status NodeManager "$RE_NM" ;;
esac
}
# restart = stop rồi start
if [[ $ACTION == restart ]]; then ACTION=stop; do_action; ACTION=start; do_action; else do_action; fi
