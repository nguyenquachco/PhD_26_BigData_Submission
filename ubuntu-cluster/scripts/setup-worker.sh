#!/usr/bin/env bash
# =============================================================================
# setup-worker.sh - Cài đặt nút WORKER: HDFS DataNode + YARN NodeManager.
# Chạy trên máy Ubuntu trần:   sudo ./setup-worker.sh --hostname worker1 [tuỳ chọn]
# Ví dụ:  sudo ./setup-worker.sh --hostname worker2 --ip 172.30.0.12 \
#                 --master-host master --master-ip 172.30.0.10
# Nếu không có --hostname thì dùng worker đầu tiên trong --workers (mặc định worker1).
# Danh sách --workers phải GIỐNG với danh sách đã dùng ở setup-master.sh.
# =============================================================================
set -Eeuo pipefail   # dừng ngay khi có lỗi (-E -e -u -o pipefail; xem giải thích ở setup-master.sh)

# ---- Phiên bản phần mềm ----
# Worker chỉ cần Java + Hadoop (DataNode, NodeManager); không cài Hive/Spark vì job được gửi từ master/hiveserver2.
# Phiên bản phải GIỐNG master, nếu lệch bản chính, các daemon không nói chuyện được với nhau.
: "${JAVA_VERSION:=17}"
: "${HADOOP_VERSION:=3.5.0}"

ROLE=worker
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"
usage() { echo "Cài đặt WORKER (DataNode, NodeManager). Cách dùng: sudo $0 [tuỳ chọn]"; usage_common; }

# ---- Trình tự cài đặt ----
require_root "$@"      # cần root (tự chạy lại bằng sudo nếu chưa)
parse_args "$@"        # đọc --hostname, --ip, --workers, --master-ip, ...
bootstrap_os           # cài gói nền tảng
resolve_worker         # xác định worker này là ai: tên (--hostname hoặc worker đầu danh sách) và IP

set_hostname; ensure_hosts; configure_network   # tên máy, /etc/hosts cả cụm, IP
create_user "$HADOOP_USER" "$HADOOP_PASSWORD"   # user hadoop
setup_sshd; start_sshd; setup_user_ssh "$HADOOP_USER"   # SSH
install_java; install_hadoop                    # JDK + Hadoop vào /opt
configure_hadoop       # cùng bộ file XML như master (DataNode/NodeManager đọc fs.defaultFS, yarn.resourcemanager.hostname...)
save_env               # lưu cấu hình cho start-worker.sh
log "Xong. Bước tiếp theo:  sudo ./start-worker.sh"
