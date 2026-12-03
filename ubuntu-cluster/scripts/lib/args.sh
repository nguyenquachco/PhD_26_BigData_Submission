# shellcheck shell=bash disable=SC2034,SC2154
# =============================================================================
# lib/args.sh - Đọc tham số dòng lệnh dùng chung và nạp cấu hình đã lưu.
# =============================================================================

# usage_common: phần trợ giúp chung (mỗi script vai trò in phần riêng rồi gọi hàm này).
# Heredoc 'EOF' có dấu nháy đơn => bash KHÔNG thay thế biến bên trong, in nguyên văn.
usage_common() {
  cat <<'EOF'
Tham số mạng/tên máy (đều tuỳ chọn, có mặc định):
  --hostname TÊN            tên máy của nút này
  --ip IP                   địa chỉ IP của nút này
  --master-host TÊN  --master-ip IP
  --workers "w1=ip1,w2=ip2" danh sách worker (tên=ip, ngăn cách bằng dấu phẩy)
  --postgres-host TÊN  --postgres-ip IP
  --hive-host TÊN      --hive-ip IP            (máy chạy HiveServer2/metastore)
  --superset-host TÊN  --superset-ip IP
  --client-host TÊN    --client-ip IP          (máy khách: Python, Streamlit, VS Code)
  --extra-hosts "ip=tên,..."  thêm các dòng vào /etc/hosts
  --hadoop-password MK      mật khẩu user hadoop (mặc định: hadoop)
  --downloads-dir DIR       thư mục chứa bộ cài (mặc định: ./downloads cạnh script)
Đặt IP tĩnh trên máy thật (bỏ qua trong container, nơi Docker cấp IP):
  --set-static-ip           ghi netplan và áp dụng
  --iface IF  --prefix N  --gateway IP  --dns "ip,ip"
Phiên bản (nếu nêu rõ thì bắt buộc đúng bản đó; nếu không nêu, ưu tiên bộ cài có trong downloads):
  --java-version V  --hadoop-version V  --hive-version V  --spark-version V
  --tez-version V   --jdbc-version V    --superset-version V
Khác:
  --yarn-mem MB  --yarn-vcores N        tài nguyên YARN mỗi worker (mặc định 3072 / 4)
  -h, --help
EOF
}

# _need_val "$@": kiểm tra tham số có kèm giá trị. Gọi là `_need_val "$@"` khi $1 là tên tham số,
# $2 là giá trị. Thiếu (hoặc rỗng) thì báo lỗi rõ ràng thay vì để `shift 2` lỗi khó hiểu.
_need_val() { [[ $# -ge 2 && -n "${2:-}" ]] || die "Thiếu giá trị cho tham số $1"; }

# parse_args "$@": đọc từng tham số và gán vào biến tương ứng.
# Script vai trò có thể định nghĩa hàm role_option() để xử lý tham số RIÊNG của nó:
#   role_option nhận "$@" (đối số đầu là tham số đang xét), đặt ROLE_SHIFT = số đối số đã dùng
#   (1 cho cờ không giá trị, 2 cho cờ có giá trị) và trả mã 0 nếu nhận; trả khác 0 nếu không biết tham số.
# Cờ *_VERSION_EXPLICIT=1 cho biết người dùng NÊU RÕ phiên bản => get_installer chỉ nhận đúng bản đó
# (nếu không nêu, được phép dùng bộ cài nào có sẵn trong downloads/).
parse_args() {
  while (($#)); do                       # lặp tới khi hết đối số
    case "$1" in
      start|stop|status|restart) ACTION=$1; shift ;;     # hành động cho script start-*
      -h|--help) usage; exit 0 ;;
      --hostname)       _need_val "$@"; NODE_HOSTNAME=$2; shift 2 ;;   # shift 2 = bỏ cả tên cờ lẫn giá trị
      --ip)             _need_val "$@"; NODE_IP=$2; shift 2 ;;
      --master-host)    _need_val "$@"; MASTER_HOST=$2; shift 2 ;;
      --master-ip)      _need_val "$@"; MASTER_IP=$2; shift 2 ;;
      --workers)        _need_val "$@"; WORKERS=$2; shift 2 ;;
      --postgres-host)  _need_val "$@"; POSTGRES_HOST=$2; shift 2 ;;
      --postgres-ip)    _need_val "$@"; POSTGRES_IP=$2; shift 2 ;;
      --hive-host)      _need_val "$@"; HIVE_HOST=$2; shift 2 ;;
      --hive-ip)        _need_val "$@"; HIVE_IP=$2; shift 2 ;;
      --superset-host)  _need_val "$@"; SUPERSET_HOST=$2; shift 2 ;;
      --superset-ip)    _need_val "$@"; SUPERSET_IP=$2; shift 2 ;;
      --client-host)    _need_val "$@"; CLIENT_HOST=$2; shift 2 ;;
      --client-ip)      _need_val "$@"; CLIENT_IP=$2; shift 2 ;;
      --extra-hosts)    _need_val "$@"; EXTRA_HOSTS=$2; shift 2 ;;
      --hadoop-password) _need_val "$@"; HADOOP_PASSWORD=$2; shift 2 ;;
      --downloads-dir)  _need_val "$@"; DOWNLOADS_DIR=$2; shift 2 ;;
      --set-static-ip)  SET_STATIC_IP=1; shift ;;                       # cờ không có giá trị => shift 1
      --iface)          _need_val "$@"; NET_IFACE=$2; shift 2 ;;
      --prefix)         _need_val "$@"; NET_PREFIX=$2; shift 2 ;;
      --gateway)        _need_val "$@"; NET_GATEWAY=$2; shift 2 ;;
      --dns)            _need_val "$@"; NET_DNS=$2; shift 2 ;;
      --yarn-mem)       _need_val "$@"; YARN_MEM_MB=$2; shift 2 ;;
      --yarn-vcores)    _need_val "$@"; YARN_VCORES=$2; shift 2 ;;
      --java-version)     _need_val "$@"; JAVA_VERSION=$2; JAVA_VERSION_EXPLICIT=1; shift 2 ;;
      --hadoop-version)   _need_val "$@"; HADOOP_VERSION=$2; HADOOP_VERSION_EXPLICIT=1; shift 2 ;;
      --hive-version)     _need_val "$@"; HIVE_VERSION=$2; HIVE_VERSION_EXPLICIT=1; shift 2 ;;
      --spark-version)    _need_val "$@"; SPARK_VERSION=$2; SPARK_VERSION_EXPLICIT=1; shift 2 ;;
      --tez-version)      _need_val "$@"; TEZ_VERSION=$2; TEZ_VERSION_EXPLICIT=1; shift 2 ;;
      --jdbc-version)     _need_val "$@"; POSTGRESQL_VERSION=$2; POSTGRESQL_VERSION_EXPLICIT=1; shift 2 ;;
      --superset-version) _need_val "$@"; SUPERSET_VERSION=$2; shift 2 ;;
      *)
        # Tham số lạ: hỏi hàm role_option của script vai trò (nếu có). `declare -F` kiểm tra hàm tồn tại.
        if declare -F role_option >/dev/null && ROLE_SHIFT=1 && role_option "$@"; then
          shift "$ROLE_SHIFT"
        else
          die "Tham số không hợp lệ: $1 (xem --help)"
        fi ;;
    esac
  done
}

# load_env: nạp cấu hình đã lưu bởi setup (dùng ở đầu các script start-*; gọi TRƯỚC parse_args để
# tham số dòng lệnh vẫn ghi đè được). `source` đọc file như thể gõ từng dòng của nó vào shell.
# `return 0` ở cuối để hàm không trả mã lỗi khi file chưa tồn tại (do `set -e`).
load_env() { [[ -f $ENV_FILE ]] && source "$ENV_FILE"; [[ -f $SECRETS_FILE ]] && source "$SECRETS_FILE"; return 0; }
