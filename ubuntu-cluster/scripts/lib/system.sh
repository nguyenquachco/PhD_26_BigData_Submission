# shellcheck shell=bash disable=SC2034,SC2154
# =============================================================================
# lib/system.sh - Gói hệ thống (apt), người dùng, chạy lệnh dưới user khác, chờ cổng,
# và lưu cấu hình để các script start-* dùng lại.
# =============================================================================

APT_UPDATED=0
# apt_install GÓI...: cài gói bằng apt, chỉ chạy `apt-get update` MỘT lần mỗi lần chạy script.
#   -y                   trả lời "yes" mọi câu hỏi (chạy không người trực);
#   --no-install-recommends  không cài các gói "khuyến nghị" đi kèm => nhẹ hơn, ít phụ thuộc thừa.
apt_install() {
  if [[ $APT_UPDATED == 0 ]]; then apt-get update -y; APT_UPDATED=1; fi
  apt-get install -y --no-install-recommends "$@"
}

# bootstrap_os: bộ công cụ tối thiểu mà image Ubuntu "trần" chưa có. Ý nghĩa từng gói:
#   ca-certificates     chứng chỉ gốc để curl/wget tải HTTPS được
#   curl wget           tải file
#   tar gzip xz-utils unzip   giải nén các định dạng bộ cài (.tar.gz, .tar.xz, .zip)
#   sudo                để require_root chạy lại bằng sudo
#   openssh-server/-client    SSH: Hadoop dùng SSH để điều khiển các nút
#   sshpass             nhập mật khẩu SSH tự động (chỉ dùng ở setup-ssh.sh để trao đổi khoá lần đầu)
#   procps              có pgrep/pkill/ps (quản lý tiến trình)
#   iproute2            lệnh `ip` (xem IP, đường đi)
#   iputils-ping net-tools netcat-openbsd   ping, ifconfig/netstat, nc: công cụ kiểm tra mạng
#   nano less           đọc/sửa file, xem log
#   hostname            lệnh `hostname`
#   rsync openssl       sao chép file; openssl sinh khoá ngẫu nhiên (SECRET_KEY của Superset)
#   gawk sed coreutils util-linux  công cụ xử lý văn bản và hệ thống mà script dùng (runuser nằm ở util-linux)
#   tzdata locales      múi giờ và ngôn ngữ hệ thống
bootstrap_os() {
  log "Cài các gói nền tảng (apt)..."
  apt_install ca-certificates curl wget tar gzip xz-utils unzip sudo openssh-server openssh-client \
    sshpass procps iproute2 iputils-ping net-tools netcat-openbsd nano less hostname \
    rsync openssl gawk sed coreutils util-linux tzdata locales
}

# create_user TÊN [MẬT_KHẨU]: tạo user nếu chưa có.
#   id -u            kiểm tra user đã tồn tại chưa;
#   useradd -m       tạo luôn thư mục home (/home/TÊN);  -s /bin/bash  đặt shell đăng nhập là bash;
#   chpasswd         đặt mật khẩu từ chuỗi "user:mật_khẩu" đọc từ stdin.
create_user() { # tên [mật_khẩu]
  local u=$1 pw=${2:-}
  id -u "$u" >/dev/null 2>&1 || useradd -m -s /bin/bash "$u"
  [[ -z $pw ]] || echo "$u:$pw" | chpasswd
}

# run_as USER LỆNH...: chạy LỆNH bằng USER trong một shell đăng nhập, với PATH ưu tiên
# Spark/Hive/Hadoop/Java của cụm (để `hdfs`, `yarn`, `hive`... đúng bản đã cài, không lẫn lệnh trùng tên của hệ thống).
#   runuser -l USER -c '...' : chạy lệnh dưới USER, -l = shell đăng nhập (nạp profile, HOME đúng);
#   Với Hadoop, thêm cả $HADOOP_HOME/sbin vào PATH (nơi có các script quản trị).
#   \$PATH được thoát (escape) để nó được mở rộng bên trong shell của USER, không phải ở đây.
run_as() {
  local u=$1 pre="" d; shift
  for d in "${SPARK_HOME:-}" "${HIVE_HOME:-}" "${HADOOP_HOME:-}" "${JAVA_HOME:-}"; do
    [[ -n $d && -d $d/bin ]] && pre+="$d/bin:"
  done
  [[ -d ${HADOOP_HOME:-/nonexistent}/sbin ]] && pre+="$HADOOP_HOME/sbin:"
  runuser -l "$u" -c "export PATH=${pre}\$PATH; $*"
}

# wait_tcp HOST PORT [GIÂY]: chờ tới khi kết nối TCP tới HOST:PORT thành công (trả 0) hoặc hết giờ (trả 1).
#   `exec 3<>/dev/tcp/host/port` là tính năng riêng của bash: mở kết nối TCP tới host:port gắn vào
#   file descriptor 3; thành công nghĩa là cổng đang mở. Bao trong ( ) để mở ở shell con và tự đóng.
#   Thử mỗi 2 giây; mặc định chờ tối đa 120 giây.
wait_tcp() {
  local h=$1 p=$2 t=${3:-120} i=0
  until (exec 3<>"/dev/tcp/$h/$p") 2>/dev/null; do
    ((i += 2)); ((i > t)) && return 1; sleep 2
  done
}

# is_running REGEX: có tiến trình nào có dòng lệnh khớp REGEX không (pgrep -f = so khớp toàn bộ dòng lệnh).
is_running() { pgrep -f "$1" >/dev/null 2>&1; }

# save_secret TÊN GIÁ_TRỊ: lưu (hoặc cập nhật) một dòng TÊN=GIÁ_TRỊ trong SECRETS_FILE (chỉ root đọc: chmod 600).
#   printf '%q' tự thoát ký tự đặc biệt để khi `source` lại, giá trị vẫn nguyên vẹn (kể cả có dấu cách, $, nháy).
#   Cách làm: lọc bỏ dòng cũ cùng tên (grep -v), thêm dòng mới, rồi ghi tại chỗ.
save_secret() {
  touch "$SECRETS_FILE"; chmod 600 "$SECRETS_FILE"
  grep -v "^$1=" "$SECRETS_FILE" >"$SECRETS_FILE.tmp" || true
  printf '%s=%q\n' "$1" "$2" >>"$SECRETS_FILE.tmp"; cat "$SECRETS_FILE.tmp" >"$SECRETS_FILE"; rm -f "$SECRETS_FILE.tmp"
}

# setup_cluster_path: đưa $COMMON_DIR (trong container: /opt/cluster-scripts) vào PATH để gõ tên script (vd. start-master.sh)
# ở BẤT KỲ thư mục nào, với MỌI cách vào máy, kể cả khi là root. Có 3 chỗ vì mỗi cách mở shell nạp file khác nhau:
#  (1) /etc/profile.d/cluster-scripts.sh   shell ĐĂNG NHẬP (ssh, `su -`, `bash -l`). Dòng `case` chỉ thêm khi PATH chưa có
#      thư mục này, tránh PATH phình ra mỗi lần nạp lại;
#  (2) /etc/bash.bashrc                    shell TƯƠNG TÁC không đăng nhập (`docker exec -it master bash`, terminal của VS Code):
#      Ubuntu nạp file này cho cả root lẫn user thường, nên dòng nạp (1) được thêm vào đây;
#  (3) sudoers `secure_path`               `sudo` bỏ qua PATH của bạn và dùng PATH cố định (secure_path), nên `sudo setup-x.sh`
#      sẽ báo "command not found" nếu không thêm thư mục này vào secure_path. File đặt trong /etc/sudoers.d (mode 440 -
#      sudo bắt buộc), tên 91- để nạp sau file mặc định; `visudo -cf` kiểm tra cú pháp TRƯỚC khi cài (sai cú pháp sudoers
#      có thể làm hỏng sudo hoàn toàn).
setup_cluster_path() {
  # Heredoc KHÔNG có nháy: $COMMON_DIR được thay ngay bây giờ, còn \$PATH được giữ nguyên để tính khi shell nạp file.
  cat >/etc/profile.d/cluster-scripts.sh <<EOF
case ":\$PATH:" in *":$COMMON_DIR:"*) ;; *) export PATH="$COMMON_DIR:\$PATH" ;; esac
EOF
  grep -q cluster-scripts.sh /etc/bash.bashrc 2>/dev/null || \
    echo '[ -f /etc/profile.d/cluster-scripts.sh ] && . /etc/profile.d/cluster-scripts.sh' >>/etc/bash.bashrc
  if [[ -d /etc/sudoers.d ]]; then
    local t; t=$(mktemp)
    printf 'Defaults secure_path="%s:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"\n' "$COMMON_DIR" >"$t"
    if visudo -cf "$t" >/dev/null 2>&1; then install -m 440 "$t" /etc/sudoers.d/91-cluster-scripts
    else warn "Không cài được secure_path cho sudo (visudo báo lỗi cú pháp)."; fi
    rm -f "$t"
  fi
}

# Danh sách biến cần nhớ giữa setup và start: tên máy/IP, bản đồ cụm, tài nguyên YARN,
# đường dẫn cài đặt (*_HOME), phiên bản và vài tuỳ chọn của từng vai trò.
SAVE_VARS=(NODE_HOSTNAME NODE_IP MASTER_HOST MASTER_IP WORKERS POSTGRES_HOST POSTGRES_IP HIVE_HOST HIVE_IP
  SUPERSET_HOST SUPERSET_IP EXTRA_HOSTS YARN_MEM_MB YARN_VCORES JAVA_HOME HADOOP_HOME HADOOP_CONF_DIR HIVE_HOME
  TEZ_HOME SPARK_HOME JAVA_VERSION HADOOP_VERSION HIVE_VERSION SPARK_VERSION TEZ_VERSION POSTGRESQL_VERSION
  SUPERSET_VERSION METASTORE_HOST HIVE_LOCAL_METASTORE SUPERSET_PORT SUPERSET_HOME PG_VERSION
  CLIENT_HOST CLIENT_IP CLIENT_USER CLIENT_PROJECT_DIR CODE_SERVER_PORT)

# save_env: lưu cấu hình cụm vào ENV_FILE để start-*.sh dùng lại, đồng thời tạo file profile.d để mọi
# shell đăng nhập có sẵn JAVA_HOME/HADOOP_HOME... và PATH.
#  - `${!v+x}` kiểm tra biến có tên trong $v đã được đặt (kể cả rỗng) hay chưa.
#  - Gộp với giá trị đã lưu của vai trò khác trên CÙNG máy (vd. máy vừa là master vừa là hiveserver2).
#  - ENV_FILE chmod 644 vì không có mật khẩu; mật khẩu nằm ở SECRETS_FILE (600).
#  - Dòng thêm vào /etc/bash.bashrc để cả shell không phải "login" (vd. `docker exec -it ... bash`) cũng nạp PATH;
#    riêng PATH của thư mục script do setup_cluster_path lo (shell đăng nhập, không đăng nhập và sudo).
save_env() {
  save_secret HADOOP_PASSWORD "$HADOOP_PASSWORD"
  local v tmp; tmp=$(mktemp)
  for v in "${SAVE_VARS[@]}"; do [[ -n ${!v+x} ]] && printf '%s=%q\n' "$v" "${!v}" >>"$tmp"; done
  if [[ -f $ENV_FILE ]]; then
    for v in "${SAVE_VARS[@]}"; do
      grep -q "^$v=" "$tmp" || grep "^$v=" "$ENV_FILE" >>"$tmp" || true
    done
  fi
  cat "$tmp" >"$ENV_FILE"; chmod 644 "$ENV_FILE"; rm -f "$tmp"
  # `set -a` làm mọi biến được gán sau đó tự động được export (cho tiến trình con);
  # vòng for thêm bin/ của từng phần mềm vào ĐẦU PATH để lệnh của cụm được ưu tiên.
  cat >"$PROFILE_FILE" <<'EOF'
# Sinh bởi script cài cụm Hadoop
if [ -f /etc/hadoop-cluster.env ]; then set -a; . /etc/hadoop-cluster.env; set +a; fi
for d in "$JAVA_HOME" "$HADOOP_HOME" "$HIVE_HOME" "$SPARK_HOME"; do
  [ -n "$d" ] && [ -d "$d/bin" ] && PATH="$d/bin:$PATH"
done
[ -n "$HADOOP_HOME" ] && [ -d "$HADOOP_HOME/sbin" ] && PATH="$HADOOP_HOME/sbin:$PATH"
export PATH
EOF
  setup_cluster_path   # đưa thư mục script vào PATH của mọi loại shell (xem hàm setup_cluster_path)
  grep -q zz-hadoop-cluster.sh /etc/bash.bashrc 2>/dev/null || \
    echo '[ -f /etc/profile.d/zz-hadoop-cluster.sh ] && . /etc/profile.d/zz-hadoop-cluster.sh' >>/etc/bash.bashrc
  log "Đã lưu cấu hình vào $ENV_FILE"
}
