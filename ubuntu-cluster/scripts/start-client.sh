#!/usr/bin/env bash
# =============================================================================
# start-client.sh - Khởi chạy các dịch vụ của máy CLIENT: sshd và code-server (VS Code trên trình duyệt).
# Cách dùng:  sudo ./start-client.sh [start|stop|status|restart] [tuỳ chọn]
#   --no-code-server   không bật code-server
# Ứng dụng Streamlit KHÔNG tự chạy lúc khởi động: bạn chạy khi cần bằng
#   cd ~/Documents/PhD/Study/2026-2027/BigData/FinalProject/example && ./run.sh
# =============================================================================
set -Eeuo pipefail   # dừng ngay khi có lỗi
ROLE=client
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"

CS_START=1
role_option() { case $1 in --no-code-server) CS_START=0; ROLE_SHIFT=1 ;; *) return 1 ;; esac; }
usage() { echo "Khởi chạy CLIENT. Cách dùng: sudo $0 [start|stop|status|restart] [--no-code-server]"; usage_common; }

require_root "$@"
load_env             # nạp cấu hình đã lưu bởi setup-client.sh (user, thư mục dự án, cổng...)
parse_args "$@"
ACTION=${ACTION:-start}
: "${CLIENT_USER:?Chưa chạy setup-client.sh}"; : "${CLIENT_PROJECT_DIR:?Chưa chạy setup-client.sh}"
CODE_SERVER_PORT=${CODE_SERVER_PORT:-8080}
# Nhận diện tiến trình code-server qua đường dẫn chương trình Node của nó (pgrep -f so khớp toàn bộ dòng lệnh).
RE_CS='/usr/lib/code-server/lib/node'
# Nhận diện các ứng dụng Streamlit đang chạy (chỉ để hiển thị ở `status`; client không tự bật chúng).
RE_ST='streamlit run'
HAVE_CS=0; command -v code-server >/dev/null 2>&1 && HAVE_CS=1
CS_LOG="$(getent passwd "$CLIENT_USER" | cut -d: -f6)/code-server.log"

do_action() {
case $ACTION in
  start)
    ensure_hosts; start_sshd      # ghi lại /etc/hosts (Docker ghi đè khi container khởi động lại), bật sshd cho SSH từ PC
    if [[ $CS_START == 1 && $HAVE_CS == 1 ]]; then
      if is_running "$RE_CS"; then log "code-server đã chạy sẵn"; else
        log "Khởi động code-server (cổng $CODE_SERVER_PORT)"
        # Chạy bằng user lập trình, nền (setsid nohup), mở sẵn thư mục dự án. Cấu hình (cổng, mật khẩu) lấy từ ~/.config/code-server/config.yaml.
        # Dùng `cd ...;` (không phải `&&`) để chỉ lệnh code-server chạy nền, tránh làm treo lệnh gọi script qua đường ống.
        run_as "$CLIENT_USER" "cd $CLIENT_PROJECT_DIR; setsid nohup code-server $CLIENT_PROJECT_DIR >$CS_LOG 2>&1 </dev/null &"
        wait_tcp localhost "$CODE_SERVER_PORT" 60 || warn "code-server chưa mở cổng $CODE_SERVER_PORT (xem $CS_LOG)"
      fi
      log "VS Code trên trình duyệt: http://localhost:<cổng đã ánh xạ> (mặc định 8080), đăng nhập bằng mật khẩu của user $CLIENT_USER"
    fi
    log "SSH từ PC:  ssh -p <cổng đã ánh xạ, mặc định 2222> $CLIENT_USER@localhost"
    log "Chạy ứng dụng Streamlit mẫu (không tự chạy):  cd $CLIENT_PROJECT_DIR/example && ./run.sh"
    ;;
  stop)
    [[ $HAVE_CS == 1 ]] && stop_proc "$RE_CS" code-server
    ;;
  status)
    proc_status sshd "sshd"
    [[ $HAVE_CS == 1 ]] && proc_status code-server "$RE_CS"
    proc_status "Streamlit (tay)" "$RE_ST"
    ;;
esac
}
# restart = stop rồi start
if [[ $ACTION == restart ]]; then ACTION=stop; do_action; ACTION=start; do_action; else do_action; fi
