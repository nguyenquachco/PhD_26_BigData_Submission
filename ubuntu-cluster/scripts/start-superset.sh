#!/usr/bin/env bash
# =============================================================================
# start-superset.sh - Khởi chạy Superset (gunicorn). Lần đầu: nâng cấp CSDL metadata, tạo tài khoản
# admin, nạp quyền mặc định, tạo sẵn kết nối "Hive" tới HiveServer2.
# Cách dùng:  sudo ./start-superset.sh [start|stop|status|restart]
# =============================================================================
set -Eeuo pipefail   # dừng ngay khi có lỗi
ROLE=superset
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"
usage() { echo "Khởi chạy SUPERSET. Cách dùng: sudo $0 [start|stop|status|restart]"; usage_common; }

require_root "$@"
load_env
parse_args "$@"
ACTION=${ACTION:-start}
# Giá trị lấy từ cấu hình đã lưu bởi setup-superset.sh; nếu thiếu thì dùng mặc định.
SUPERSET_PORT=${SUPERSET_PORT:-8088}
SUPERSET_HOME=${SUPERSET_HOME:-/opt/superset-app}
SUPERSET_USER=superset
VENV=$SUPERSET_HOME/venv      # môi trường ảo Python chứa Superset
[[ -x $VENV/bin/superset ]] || die "Chưa cài Superset. Hãy chạy setup-superset.sh trước."
RE_SS='superset.app:create_app'   # regex nhận diện tiến trình gunicorn của Superset (có trong dòng lệnh)
LOGD=$LOG_ROOT/superset

# sup LỆNH...: chạy lệnh bằng user superset với môi trường đúng.
#   runuser -u superset -- CMD   chạy CMD dưới user superset (không cần mật khẩu vì đang là root);
#   env HOME=... PATH=...        đặt HOME (nơi Superset ghi file tạm) và đặt venv/bin lên đầu PATH để lệnh `superset` là bản trong venv;
#   SUPERSET_CONFIG_PATH         đường dẫn superset_config.py;
#   FLASK_APP=superset           cho Flask biết ứng dụng cần nạp khi chạy các lệnh quản trị.
sup() {
  runuser -u "$SUPERSET_USER" -- env HOME="$SUPERSET_HOME" PATH="$VENV/bin:$PATH" \
    SUPERSET_CONFIG_PATH="$SUPERSET_HOME/superset_config.py" FLASK_APP=superset "$@"
}

do_action() {
  case $ACTION in
    start)
      ensure_hosts; start_sshd; mkdir -p "$LOGD"; chown "$SUPERSET_USER:$SUPERSET_USER" "$LOGD"
      log "Chờ PostgreSQL $POSTGRES_HOST:5432 ..."
      wait_tcp "$POSTGRES_HOST" 5432 180 || die "Không kết nối được PostgreSQL. Hãy chạy start-postgres.sh trước."
      log "Nâng cấp CSDL metadata Superset..."
      sup superset db upgrade     # tạo/cập nhật các bảng metadata trong PostgreSQL theo phiên bản Superset (an toàn khi chạy lại)
      # Khởi tạo lần đầu, đánh dấu bằng file .initialized để các lần sau bỏ qua.
      if [[ ! -f $SUPERSET_HOME/.initialized ]]; then
        log "Khởi tạo lần đầu: tài khoản admin và quyền mặc định..."
        # fab create-admin: tạo tài khoản quản trị (flask-appbuilder). `|| true` vì nếu tài khoản đã có thì lệnh báo lỗi nhưng không sao.
        sup superset fab create-admin --username "${ADMIN_USER:-admin}" --firstname Admin --lastname User \
          --email admin@example.com --password "${ADMIN_PASSWORD:-admin}" || true
        sup superset init           # nạp vai trò và quyền mặc định (Admin, Alpha, Gamma...)
        touch "$SUPERSET_HOME/.initialized"
      fi
      # set-database-uri: tạo sẵn kết nối "Hive" tới HiveServer2 (hive://user@host:10000/database) để dùng ngay trong SQL Lab.
      sup superset set-database-uri -d "Hive" -u "hive://$HADOOP_USER@$HIVE_HOST:10000/default" \
        || warn "Chưa tạo được kết nối Hive; thêm tay trong giao diện (Settings > Database Connections)."
      if is_running "$RE_SS"; then
        log "Superset đã chạy sẵn"
      else
        log "Khởi động Superset (cổng $SUPERSET_PORT)"
        # gunicorn: máy chủ WSGI chạy ứng dụng Flask của Superset. Tham số:
        #   -w 2                       2 tiến trình xử lý (worker) - đủ cho học tập, ít tốn RAM;
        #   --timeout 300              cho phép một yêu cầu chạy tới 300 giây (truy vấn Hive/Tez chậm) trước khi worker bị giết;
        #   --limit-request-line 0 / --limit-request-field_size 0   bỏ giới hạn độ dài dòng yêu cầu/header (URL của Superset có thể rất dài);
        #   -b 0.0.0.0:PORT           lắng nghe mọi card mạng ở cổng PORT;
        #   "superset.app:create_app()" hàm tạo ứng dụng (kiểu module:hàm);
        # setsid nohup ... &          chạy nền, tách khỏi terminal (xem start_bg ở start-hiveserver2.sh).
        runuser -u "$SUPERSET_USER" -- env HOME="$SUPERSET_HOME" PATH="$VENV/bin:$PATH" \
          SUPERSET_CONFIG_PATH="$SUPERSET_HOME/superset_config.py" FLASK_APP=superset \
          setsid nohup "$VENV/bin/gunicorn" -w 2 --timeout 300 --limit-request-line 0 --limit-request-field_size 0 \
          -b "0.0.0.0:$SUPERSET_PORT" "superset.app:create_app()" >"$LOGD/superset.log" 2>&1 </dev/null &
      fi
      wait_tcp localhost "$SUPERSET_PORT" 120 || die "Superset chưa mở cổng $SUPERSET_PORT (xem $LOGD/superset.log)"
      log "Superset sẵn sàng: http://${NODE_HOSTNAME:-localhost}:$SUPERSET_PORT  (tài khoản ${ADMIN_USER:-admin} / mật khẩu đã đặt lúc cài)"
      ;;
    stop)
      stop_proc "$RE_SS" Superset      # SIGTERM, chờ tối đa 60 giây, nếu không thoát thì kill -9
      ;;
    status)
      proc_status Superset "$RE_SS"
      ;;
  esac
}
# restart = stop, nghỉ 2 giây, start
if [[ $ACTION == restart ]]; then ACTION=stop; do_action; sleep 2; ACTION=start; do_action; else do_action; fi
