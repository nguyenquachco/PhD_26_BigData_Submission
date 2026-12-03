#!/usr/bin/env bash
# =============================================================================
# setup-postgres.sh - Cài đặt nút POSTGRES: máy chủ PostgreSQL lưu metadata của Hive Metastore
# và của Superset. Tạo sẵn 2 user + 2 cơ sở dữ liệu.
# Chạy trên Ubuntu trần:   sudo ./setup-postgres.sh [tuỳ chọn]
# (PostgreSQL server cài bằng apt; driver JDBC 42.7.4 được cài ở vai trò hiveserver2.)
# =============================================================================
set -Eeuo pipefail   # dừng ngay khi có lỗi
ROLE=postgres
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"

# Mỗi ứng dụng có user + CSDL RIÊNG (nguyên tắc đặc quyền tối thiểu: user hive không đọc được dữ liệu của superset).
# Mật khẩu mặc định = tên user cho tiện học tập; ĐỔI bằng --hive-db-password / --superset-db-password khi dùng thật.
HIVE_DB=metastore; HIVE_DB_USER=hive; HIVE_DB_PASSWORD=hive
SUPERSET_DB=superset; SUPERSET_DB_USER=superset; SUPERSET_DB_PASSWORD=superset
ALLOW_CIDR=""   # dải IP được phép kết nối vào PostgreSQL (ghi vào pg_hba.conf)
role_option() {
  case $1 in
    --allow-cidr)            _need_val "$@"; ALLOW_CIDR=$2; ROLE_SHIFT=2 ;;
    --hive-db-password)      _need_val "$@"; HIVE_DB_PASSWORD=$2; ROLE_SHIFT=2 ;;
    --superset-db-password)  _need_val "$@"; SUPERSET_DB_PASSWORD=$2; ROLE_SHIFT=2 ;;
    *) return 1 ;;
  esac
}
usage() {
  cat <<USAGE
Cài đặt POSTGRES. Cách dùng: sudo $0 [tuỳ chọn]
  --allow-cidr CIDR            dải IP được kết nối (mặc định: mạng /24 của nút này)
  --hive-db-password MK        mật khẩu user hive, CSDL metastore (mặc định: hive)
  --superset-db-password MK    mật khẩu user superset, CSDL superset (mặc định: superset)
USAGE
  usage_common
}

require_root "$@"
parse_args "$@"
bootstrap_os
resolve_self_as POSTGRES_HOST POSTGRES_IP
# Mật khẩu được chèn thẳng vào câu SQL bên dưới nên chỉ cho phép ký tự an toàn (chữ, số, _ . @ % + = -);
# nếu có dấu nháy thì câu SQL bị hỏng hoặc bị chèn lệnh (SQL injection).
for p in "$HIVE_DB_PASSWORD" "$SUPERSET_DB_PASSWORD"; do
  [[ $p =~ ^[A-Za-z0-9_.@%+=-]+$ ]] || die "Mật khẩu CSDL chỉ nên gồm chữ, số và _ . @ % + = - (tránh dấu nháy)."
done
# Mặc định chỉ cho mạng /24 của chính máy này kết nối (vd. 172.30.0.20 -> 172.30.0.0/24): không mở cho cả Internet.
[[ -n $ALLOW_CIDR ]] || ALLOW_CIDR="${POSTGRES_IP%.*}.0/24"

set_hostname; ensure_hosts; configure_network
setup_sshd; start_sshd
log "Cài PostgreSQL từ kho Ubuntu..."
# ---- Dữ liệu cũ nằm sẵn trong volume (container bị xoá rồi tạo lại với cùng volume) ----
# Gói postgresql tự tạo một cụm "main" mới khi cài; nếu thư mục dữ liệu đã tồn tại (từ volume cũ) thì việc cài sẽ lỗi.
# Cách xử lý: nếu PostgreSQL chưa được cài mà thư mục /var/lib/postgresql/<ver>/main đã có dữ liệu, đổi tên nó
# sang main.keep trước khi cài, rồi đặt lại vào chỗ cũ sau khi cài xong (các user/CSDL/dữ liệu cũ được giữ nguyên).
PG_KEEP=""
if ! dpkg -s postgresql >/dev/null 2>&1; then
  for d in /var/lib/postgresql/*/main; do
    if [[ -f $d/PG_VERSION ]]; then PG_KEEP=$d; mv "$d" "$d.keep"; log "Phát hiện dữ liệu PostgreSQL cũ ở $d, sẽ dùng lại"; fi
  done
fi
apt_install postgresql postgresql-contrib   # server + các tiện ích mở rộng (contrib)
# Phiên bản do Ubuntu quyết định (24.04 = 16); lấy bản số lớn nhất trong /usr/lib/postgresql để không phải đoán.
PG_VERSION=$(ls /usr/lib/postgresql | sort -V | tail -1)
PG_CONF=/etc/postgresql/$PG_VERSION/main
if [[ -n $PG_KEEP ]]; then
  if [[ $(cat "$PG_KEEP.keep/PG_VERSION") == "$PG_VERSION" ]]; then
    pg_ctlcluster "$PG_VERSION" main stop 2>/dev/null || true       # dừng cụm rỗng mới tạo
    [[ $PG_KEEP == "/var/lib/postgresql/$PG_VERSION/main" ]] && rm -rf "$PG_KEEP" && mv "$PG_KEEP.keep" "$PG_KEEP"
    chown -R postgres:postgres "$PG_KEEP"
    log "Đã khôi phục dữ liệu PostgreSQL cũ (phiên bản $PG_VERSION)"
  else
    warn "Dữ liệu cũ là bản PostgreSQL khác ($(cat "$PG_KEEP.keep/PG_VERSION")), giữ nguyên ở $PG_KEEP.keep, KHÔNG dùng."
  fi
fi

# File cấu hình bổ sung trong conf.d/ (PostgreSQL tự đọc, không phải sửa postgresql.conf gốc):
#   listen_addresses = '*'  lắng nghe trên mọi card mạng (mặc định chỉ localhost nên máy khác không kết nối được);
#   max_connections = 200   số kết nối đồng thời tối đa (mặc định 100); Hive Metastore + Superset + gunicorn mở nhiều kết nối.
printf "listen_addresses = '*'\nmax_connections = 200\n" >"$PG_CONF/conf.d/50-hadoop-cluster.conf"
# pg_hba.conf = "ai được vào bằng cách nào". Dòng thêm vào: kiểu host (TCP/IP), mọi CSDL, mọi user,
# từ dải ALLOW_CIDR, xác thực bằng mật khẩu băm scram-sha-256 (an toàn hơn md5/password).
replace_block "$PG_CONF/pg_hba.conf" hadoop-cluster "host    all    all    $ALLOW_CIDR    scram-sha-256"

# Không có systemd nên khởi động bằng pg_ctlcluster. pg_lsclusters -h (bỏ dòng tiêu đề) cột 4 là trạng thái (online/down).
pg_lsclusters -h | awk '{print $4}' | grep -q online || pg_ctlcluster "$PG_VERSION" main start
pg_ctlcluster "$PG_VERSION" main reload || true     # nạp lại cấu hình (pg_hba.conf) mà không ngắt kết nối
until runuser -u postgres -- pg_isready -q; do sleep 1; done   # pg_isready: chờ tới khi máy chủ nhận kết nối (-q: im lặng)

log "Tạo user và cơ sở dữ liệu cho Hive Metastore và Superset..."
# Chạy SQL bằng user hệ thống postgres (superuser của PostgreSQL, xác thực "peer" qua socket nên không cần mật khẩu).
#   psql -X                   không đọc ~/.psqlrc (kết quả ổn định);
#   -q                        im lặng;
#   -v ON_ERROR_STOP=1        gặp lỗi SQL là dừng ngay với mã lỗi (nếu không psql lờ lỗi và chạy tiếp).
# Khối DO: tạo ROLE nếu chưa có, có rồi thì chỉ cập nhật mật khẩu => chạy lại script nhiều lần vẫn an toàn (idempotent).
# CREATE DATABASE không chạy được trong khối DO nên dùng mẹo: SELECT sinh ra câu lệnh CREATE DATABASE khi CSDL chưa có,
# rồi \gexec thực thi kết quả đó. TEMPLATE template0 + ENCODING UTF8: CSDL luôn là UTF-8, không phụ thuộc locale máy.
runuser -u postgres -- psql -X -q -v ON_ERROR_STOP=1 <<SQL
DO \$\$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$HIVE_DB_USER') THEN CREATE ROLE $HIVE_DB_USER LOGIN PASSWORD '$HIVE_DB_PASSWORD';
  ELSE ALTER ROLE $HIVE_DB_USER LOGIN PASSWORD '$HIVE_DB_PASSWORD'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$SUPERSET_DB_USER') THEN CREATE ROLE $SUPERSET_DB_USER LOGIN PASSWORD '$SUPERSET_DB_PASSWORD';
  ELSE ALTER ROLE $SUPERSET_DB_USER LOGIN PASSWORD '$SUPERSET_DB_PASSWORD'; END IF;
END \$\$;
SELECT 'CREATE DATABASE $HIVE_DB OWNER $HIVE_DB_USER ENCODING ''UTF8'' TEMPLATE template0'
  WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '$HIVE_DB')\gexec
SELECT 'CREATE DATABASE $SUPERSET_DB OWNER $SUPERSET_DB_USER ENCODING ''UTF8'' TEMPLATE template0'
  WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '$SUPERSET_DB')\gexec
SQL
save_secret HIVE_DB_PASSWORD "$HIVE_DB_PASSWORD"
save_secret SUPERSET_DB_PASSWORD "$SUPERSET_DB_PASSWORD"
save_env
log "Xong. CSDL: $HIVE_DB (user $HIVE_DB_USER), $SUPERSET_DB (user $SUPERSET_DB_USER). Bước tiếp theo: sudo ./start-postgres.sh"
