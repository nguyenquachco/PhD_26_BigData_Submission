#!/usr/bin/env bash
# =============================================================================
# setup-superset.sh - Cài đặt nút SUPERSET: Apache Superset + driver PyHive để truy vấn HiveServer2.
# Metadata của Superset lưu ở PostgreSQL (CSDL "superset" do setup-postgres.sh tạo).
# Chạy trên Ubuntu trần:   sudo ./setup-superset.sh [tuỳ chọn]
# Ví dụ:  sudo ./setup-superset.sh --hostname superset --ip 172.30.0.40 \
#                 --postgres-ip 172.30.0.20 --hive-ip 172.30.0.30
# Superset 4.x chưa hỗ trợ Python 3.12 của Ubuntu 24.04, nên script dùng `uv` để tải Python
# $SUPERSET_PYTHON riêng cho môi trường ảo (không đụng tới Python của hệ thống).
# =============================================================================
set -Eeuo pipefail   # dừng ngay khi có lỗi

# ---- Phiên bản phần mềm ----
: "${SUPERSET_VERSION:=4.1.2}"   # bản 4.x ổn định, có sẵn trên PyPI
: "${SUPERSET_PYTHON:=3.11}"     # Superset 4.1 hỗ trợ Python 3.9-3.11; Ubuntu 24.04 có 3.12 nên cần Python riêng

ROLE=superset
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"

SUPERSET_PORT=8088                              # cổng web (8088 là mặc định của Superset; trùng cổng YARN nên đừng đặt chung máy với master)
SUPERSET_USER=superset                          # user hệ điều hành riêng chạy Superset (không dùng root)
SUPERSET_HOME=/opt/superset-app                 # nơi chứa môi trường ảo Python và file cấu hình
SUPERSET_DB=superset; SUPERSET_DB_USER=superset; SUPERSET_DB_PASSWORD=superset   # CSDL metadata trong PostgreSQL
ADMIN_USER=admin; ADMIN_PASSWORD=admin          # tài khoản đăng nhập web (ĐỔI khi dùng thật)
role_option() {
  case $1 in
    --port)                  _need_val "$@"; SUPERSET_PORT=$2; ROLE_SHIFT=2 ;;
    --python-version)        _need_val "$@"; SUPERSET_PYTHON=$2; ROLE_SHIFT=2 ;;
    --admin-user)            _need_val "$@"; ADMIN_USER=$2; ROLE_SHIFT=2 ;;
    --admin-password)        _need_val "$@"; ADMIN_PASSWORD=$2; ROLE_SHIFT=2 ;;
    --superset-db-password)  _need_val "$@"; SUPERSET_DB_PASSWORD=$2; ROLE_SHIFT=2 ;;
    *) return 1 ;;
  esac
}
usage() {
  cat <<USAGE
Cài đặt SUPERSET. Cách dùng: sudo $0 [tuỳ chọn]
  --port N                  cổng web (mặc định 8088)
  --admin-user U --admin-password P   tài khoản quản trị (mặc định admin / admin)
  --superset-db-password MK mật khẩu user superset trong PostgreSQL (mặc định superset)
  --python-version V        Python cho môi trường ảo (mặc định $SUPERSET_PYTHON)
USAGE
  usage_common
}

require_root "$@"
parse_args "$@"
bootstrap_os
resolve_self_as SUPERSET_HOST SUPERSET_IP

set_hostname; ensure_hosts; configure_network
setup_sshd; start_sshd
log "Cài các gói biên dịch cần cho Superset..."
# Một số thư viện Python của Superset phải biên dịch từ mã C nên cần bộ công cụ và thư viện phát triển:
#   build-essential (gcc, make), pkg-config   công cụ biên dịch;
#   python3 python3-dev python3-venv python3-pip   Python hệ thống, tệp header, tạo môi trường ảo, pip;
#   libssl-dev libffi-dev                     header cho mã hoá/SSL (cryptography...);
#   libsasl2-dev libsasl2-modules             SASL: xác thực khi kết nối Hive (PyHive + pure-sasl);
#   libldap2-dev                              LDAP (Superset/flask-appbuilder cần để cài được);
#   libpq-dev                                 header của client PostgreSQL (psycopg2).
apt_install build-essential pkg-config python3 python3-dev python3-venv python3-pip \
  libssl-dev libffi-dev libsasl2-dev libsasl2-modules libldap2-dev libpq-dev
create_user "$SUPERSET_USER"
# Tạo thư mục ứng dụng + log, giao cho user superset (chown -R: đổi chủ cả cây thư mục).
mkdir -p "$SUPERSET_HOME" "$LOG_ROOT/superset"
chown -R "$SUPERSET_USER:$SUPERSET_USER" "$SUPERSET_HOME" "$LOG_ROOT/superset"

VENV=$SUPERSET_HOME/venv
# Các gói Python cần cài vào môi trường ảo:
#   apache-superset==X            chính Superset, ghim đúng phiên bản;
#   pyhive[hive_pure_sasl]==0.7.0 driver kết nối HiveServer2 (biến thể pure-sasl: không cần biên dịch thư viện SASL của C);
#   thrift==0.20.0                giao thức thrift mà PyHive dùng; ghim bản này vì bản mới hơn không tương thích với PyHive;
#   psycopg2-binary               driver PostgreSQL (lưu metadata của Superset);
#   setuptools<81                 Superset 4.x còn dùng pkg_resources, đã bị gỡ khỏi setuptools từ bản 81;
#   marshmallow<4                 Superset/flask-appbuilder chưa tương thích marshmallow 4.
PKGS=("apache-superset==$SUPERSET_VERSION" "pyhive[hive_pure_sasl]==0.7.0" "thrift==0.20.0" psycopg2-binary
      "setuptools<81" "marshmallow<4")
# uv: trình quản lý Python/pip viết bằng Rust, rất nhanh; tải được cả bản Python riêng (Python 3.11) mà không đụng Python hệ thống.
# Đặt ở /usr/local/bin/uv (ai cũng chạy được) để user superset gọi được; cài vào thư mục của root thì user khác không đọc được.
UV=/usr/local/bin/uv
if ! runuser -u "$SUPERSET_USER" -- "$UV" --version >/dev/null 2>&1; then
  if command -v uv >/dev/null 2>&1; then
    cp -f "$(command -v uv)" "$UV"
  else
    log "Cài uv (trình quản lý Python/pip nhanh)..."
    # curl -LsSf: -L theo chuyển hướng, -s/-S im lặng nhưng vẫn báo lỗi, -f lỗi HTTP thì thất bại.
    # UV_INSTALL_DIR chỉ nơi cài; UV_NO_MODIFY_PATH=1 không sửa file profile của người dùng.
    curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR=/usr/local/bin UV_NO_MODIFY_PATH=1 sh || warn "Không cài được uv."
  fi
fi
HAVE_UV=0; runuser -u "$SUPERSET_USER" -- "$UV" --version >/dev/null 2>&1 && HAVE_UV=1
if [[ $HAVE_UV == 1 && ! -x $VENV/bin/python ]]; then
  log "Tạo môi trường ảo Python $SUPERSET_PYTHON bằng uv..."
  # uv venv --python 3.11 DIR: tạo môi trường ảo bằng Python 3.11 (tự tải về nếu máy chưa có). Môi trường ảo cô lập thư viện của Superset.
  runuser -u "$SUPERSET_USER" -- env HOME="$SUPERSET_HOME" "$UV" venv --python "$SUPERSET_PYTHON" "$VENV" || warn "uv không tạo được venv Python $SUPERSET_PYTHON."
fi
if [[ ! -x $VENV/bin/python ]]; then
  warn "Dùng Python của hệ thống $(python3 --version); Superset $SUPERSET_VERSION có thể không tương thích với Python mới (3.12 trở lên)."
  runuser -u "$SUPERSET_USER" -- python3 -m venv "$VENV"
fi
log "Cài Superset $SUPERSET_VERSION và driver Hive (mất vài phút)..."
# Cài gói: ưu tiên uv pip (nhanh); dự phòng pip thường (--no-cache-dir: không giữ bộ nhớ đệm để đỡ tốn đĩa).
if [[ $HAVE_UV == 1 ]]; then
  runuser -u "$SUPERSET_USER" -- env HOME="$SUPERSET_HOME" "$UV" pip install --python "$VENV/bin/python" "${PKGS[@]}"
else
  runuser -u "$SUPERSET_USER" -- "$VENV/bin/pip" install --no-cache-dir "${PKGS[@]}"
fi

# SECRET_KEY: khoá bí mật dùng ký cookie phiên đăng nhập và mã hoá mật khẩu kết nối lưu trong CSDL.
# openssl rand -base64 42 sinh 42 byte ngẫu nhiên mã hoá base64 (~56 ký tự). Mỗi lần cài một khoá mới.
SECRET_KEY=$(openssl rand -base64 42)
# superset_config.py: file cấu hình Python mà Superset đọc (đường dẫn qua biến SUPERSET_CONFIG_PATH).
#   SECRET_KEY                  như trên;
#   SQLALCHEMY_DATABASE_URI     nơi lưu metadata (người dùng, dashboard, kết nối) = CSDL superset trong PostgreSQL
#                               (mặc định Superset dùng SQLite - không phù hợp khi chạy nhiều tiến trình/worker);
#   SUPERSET_WEBSERVER_TIMEOUT  thời gian tối đa (giây) cho một yêu cầu web = 300, vì truy vấn Hive/Tez có thể chạy lâu.
cat >"$SUPERSET_HOME/superset_config.py" <<PYCFG
# Sinh bởi setup-superset.sh
SECRET_KEY = '$SECRET_KEY'
SQLALCHEMY_DATABASE_URI = 'postgresql+psycopg2://$SUPERSET_DB_USER:$SUPERSET_DB_PASSWORD@$POSTGRES_HOST:5432/$SUPERSET_DB'
SUPERSET_WEBSERVER_TIMEOUT = 300
PYCFG
chown "$SUPERSET_USER:$SUPERSET_USER" "$SUPERSET_HOME/superset_config.py"; chmod 600 "$SUPERSET_HOME/superset_config.py"
# File chứa mật khẩu và SECRET_KEY: chỉ user superset đọc/ghi (600).

save_secret ADMIN_USER "$ADMIN_USER"
save_secret ADMIN_PASSWORD "$ADMIN_PASSWORD"
save_env
log "Xong. Bước tiếp theo (sau khi postgres và hiveserver2 đã chạy):  sudo ./start-superset.sh"
