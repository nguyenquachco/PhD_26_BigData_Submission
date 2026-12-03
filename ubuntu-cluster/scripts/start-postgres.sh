#!/usr/bin/env bash
# =============================================================================
# start-postgres.sh - Khởi chạy/dừng PostgreSQL (không cần systemd, dùng pg_ctlcluster).
# Cách dùng:  sudo ./start-postgres.sh [start|stop|status|restart]
# =============================================================================
set -Eeuo pipefail   # dừng ngay khi có lỗi
ROLE=postgres
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"
usage() { echo "Khởi chạy POSTGRES. Cách dùng: sudo $0 [start|stop|status|restart]"; usage_common; }

require_root "$@"
load_env
parse_args "$@"
ACTION=${ACTION:-start}
# Phiên bản PostgreSQL: lấy từ cấu hình đã lưu, nếu chưa có thì dò trong /usr/lib/postgresql.
PG_VERSION=${PG_VERSION:-$(ls /usr/lib/postgresql 2>/dev/null | sort -V | tail -1)}
[[ -n $PG_VERSION ]] || die "Chưa cài PostgreSQL. Hãy chạy setup-postgres.sh trước."

do_action() {
  case $ACTION in
    start)
      ensure_hosts; start_sshd     # Docker ghi đè /etc/hosts khi container restart nên ghi lại mỗi lần
      # pg_ctlcluster <phiên_bản> main start: bật cụm tên "main" của PostgreSQL (thay cho systemctl).
      pg_lsclusters -h | awk '{print $4}' | grep -q online && log "PostgreSQL đã chạy sẵn" || pg_ctlcluster "$PG_VERSION" main start
      wait_tcp localhost 5432 60 || die "PostgreSQL không mở cổng 5432"
      log "PostgreSQL sẵn sàng tại $NODE_HOSTNAME:5432" ;;
    stop)    # stop dùng chế độ mặc định "fast": ngắt kết nối rồi tắt sạch, không mất dữ liệu
             pg_ctlcluster "$PG_VERSION" main stop || true ;;
    status)  # pg_lsclusters liệt kê cụm PostgreSQL và trạng thái online/down
             pg_lsclusters ;;
  esac
}
if [[ $ACTION == restart ]]; then ACTION=stop; do_action; ACTION=start; do_action; else do_action; fi
