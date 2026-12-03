#!/usr/bin/env bash
# =============================================================================
# setup-client.sh - Cài đặt máy KHÁCH (client): nơi bạn lập trình và chạy ứng dụng nối vào cụm.
# KHÔNG cài Hadoop, Hive, PostgreSQL hay Superset; chỉ cài những thứ để viết/chạy chương trình Python:
#   Python + môi trường ảo .venv (streamlit, PyHive, numpy, pandas, matplotlib, ...), code-server (VS Code chạy
#   trên trình duyệt), SSH (để VS Code trên PC nối vào bằng Remote-SSH) và thư mục dự án + ứng dụng Streamlit mẫu.
# Chạy trên máy Ubuntu trần đã có mạng:   sudo ./setup-client.sh [tuỳ chọn]
# Ví dụ:  sudo ./setup-client.sh --hostname client --ip 172.30.0.50
# =============================================================================
# set -E: trap ERR hoạt động trong hàm; -e: thoát khi lệnh lỗi; -u: biến chưa đặt là lỗi; -o pipefail: lỗi trong đường ống được báo.
set -Eeuo pipefail

# ---- Giá trị mặc định (ghi đè bằng biến môi trường hoặc tham số) ----
: "${CLIENT_USER:=ubuntu}"       # user thường dùng để lập trình. Chọn "ubuntu" vì đây là user có sẵn trong image Ubuntu 24.04
: "${CLIENT_PASSWORD:=ubuntu}"   # mật khẩu đăng nhập SSH/code-server. Đơn giản vì chỉ dùng trong máy học tập; đổi bằng --client-password
# Thư mục dự án, TÍNH TỪ HOME của user. Cấu trúc theo yêu cầu: Documents/PhD/Study/<năm học>/<môn>/<đề tài>
: "${CLIENT_PROJECT_REL:=Documents/PhD/Study/2026-2027/BigData/FinalProject}"
: "${CODE_SERVER_VERSION:=4.96.4}"   # phiên bản code-server (VS Code trên trình duyệt); 4.96.4 là bản ổn định đã kiểm tra
: "${CODE_SERVER_PORT:=8080}"        # cổng web của code-server (8080 là cổng mặc định của nó)

ROLE=client      # tên hiện trong log: [client] ...
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"

WITH_CODE_SERVER=1; WITH_VSCODE_DESKTOP=0
# Gói Python cài vào .venv. Giải thích từng nhóm:
#   streamlit                       khung viết ứng dụng web bằng Python;
#   numpy pandas scipy              mảng số, bảng dữ liệu, tính toán khoa học;
#   matplotlib seaborn plotly       vẽ biểu đồ (tĩnh và tương tác);
#   scikit-learn                    học máy;
#   pyarrow openpyxl                đọc/ghi Parquet/ORC-friendly và Excel;
#   requests hdfs                   gọi HTTP; `hdfs` = WebHDFS để đọc/ghi HDFS mà không cần cài Hadoop;
#   ipykernel jupyterlab            chạy notebook (.ipynb) trong VS Code / trình duyệt;
#   pyhive[hive_pure_sasl]==0.7.0   driver nối HiveServer2 (bản "pure_sasl" không cần biên dịch C);
#   thrift==0.20.0                  giao thức PyHive dùng; 0.20 chạy ổn với PyHive 0.7.0;
#   setuptools<81                   PyHive còn dùng pkg_resources, đã bị gỡ khỏi setuptools từ bản 81.
PY_PACKAGES=(streamlit numpy pandas scipy matplotlib seaborn plotly scikit-learn pyarrow openpyxl requests hdfs
  ipykernel jupyterlab "pyhive[hive_pure_sasl]==0.7.0" "thrift==0.20.0" "setuptools<81")

role_option() {
  case $1 in
    --client-user)     _need_val "$@"; CLIENT_USER=$2; ROLE_SHIFT=2 ;;
    --client-password) _need_val "$@"; CLIENT_PASSWORD=$2; ROLE_SHIFT=2 ;;
    --project-rel)     _need_val "$@"; CLIENT_PROJECT_REL=$2; ROLE_SHIFT=2 ;;
    --no-code-server)  WITH_CODE_SERVER=0; ROLE_SHIFT=1 ;;
    --code-server-version) _need_val "$@"; CODE_SERVER_VERSION=$2; CODE_SERVER_VERSION_EXPLICIT=1; ROLE_SHIFT=2 ;;
    --code-server-port)    _need_val "$@"; CODE_SERVER_PORT=$2; ROLE_SHIFT=2 ;;
    --with-vscode)     WITH_VSCODE_DESKTOP=1; ROLE_SHIFT=1 ;;
    *) return 1 ;;
  esac
}
usage() {
  cat <<EOF
Cài đặt CLIENT (Python, .venv, Streamlit, PyHive, code-server; không cài Hadoop/Hive/PostgreSQL/Superset).
Cách dùng: sudo $0 [tuỳ chọn]
  --client-user U        user dùng để lập trình (mặc định ubuntu; được thêm vào nhóm sudo)
  --client-password MK   mật khẩu của user đó cho SSH/code-server (mặc định ubuntu)
  --project-rel ĐƯỜNG    thư mục dự án tính từ home (mặc định $CLIENT_PROJECT_REL)
  --no-code-server       không cài code-server (VS Code trên trình duyệt)
  --code-server-version V  --code-server-port N   (mặc định $CODE_SERVER_VERSION / $CODE_SERVER_PORT)
  --with-vscode          cài thêm VS Code bản có giao diện của Microsoft (nặng, chỉ cần khi máy có màn hình)
EOF
  usage_common
}

# ---- Trình tự cài đặt ----
require_root "$@"            # cần root (cài gói, tạo user, sửa /etc); chưa thì tự chạy lại bằng sudo
parse_args "$@"              # đọc --hostname, --ip, ... và các tham số riêng ở trên
bootstrap_os                 # gói nền tảng (curl, ssh, sudo...) vì Ubuntu trần chưa có
resolve_self_as CLIENT_HOST CLIENT_IP   # tên máy/IP của nút này (mặc định client / 172.30.0.50)
set_hostname; ensure_hosts; configure_network   # tên máy, /etc/hosts của cả cụm (để gọi master, hiveserver2... bằng tên), IP

# ---- Gói hệ thống cho Python ----
#   python3 python3-venv python3-pip   trình thông dịch, tạo môi trường ảo, trình cài gói;
#   python3-dev                        file header, cần nếu một gói pip phải biên dịch;
#   git                                quản lý mã nguồn;  vim  trình soạn thảo dòng lệnh (ngoài nano đã có);
#   gnupg                              (dùng khi thêm kho Microsoft cho --with-vscode).
log "Cài Python và công cụ lập trình..."
apt_install python3 python3-venv python3-pip python3-dev git vim gnupg

# ---- User lập trình: mật khẩu, quyền sudo ----
create_user "$CLIENT_USER" "$CLIENT_PASSWORD"    # tạo nếu chưa có (ubuntu:24.04 đã có sẵn) và đặt mật khẩu
CLIENT_HOME=$(getent passwd "$CLIENT_USER" | cut -d: -f6)
mkdir -p "$CLIENT_HOME"; chown "$CLIENT_USER:$CLIENT_USER" "$CLIENT_HOME"   # home có thể do volume Docker tạo ra với chủ là root
# usermod -aG sudo : -a thêm (không thay) vào nhóm phụ, -G sudo = nhóm sudo (Ubuntu cho phép thành viên nhóm này dùng sudo).
usermod -aG sudo "$CLIENT_USER"
# Thêm NOPASSWD: ở máy học tập, gõ `sudo` không hỏi mật khẩu cho tiện. File riêng trong /etc/sudoers.d (mode 440 bắt buộc);
# visudo -cf kiểm tra cú pháp trước khi cài, vì sai cú pháp sudoers có thể làm hỏng sudo.
_sd=$(mktemp); echo "$CLIENT_USER ALL=(ALL) NOPASSWD:ALL" >"$_sd"
visudo -cf "$_sd" >/dev/null && install -m 440 "$_sd" "/etc/sudoers.d/90-$CLIENT_USER"
rm -f "$_sd"
log "User $CLIENT_USER (mật khẩu: $CLIENT_PASSWORD) đã vào nhóm sudo."

# ---- SSH: để PC nối vào (ssh -p 2222 ubuntu@localhost) và để VS Code Remote-SSH tự cài VS Code Server ----
setup_sshd; start_sshd; setup_user_ssh "$CLIENT_USER"

# ---- Thư mục dự án + môi trường ảo .venv ----
CLIENT_PROJECT_DIR="$CLIENT_HOME/$CLIENT_PROJECT_REL"
as_user() { runuser -u "$CLIENT_USER" -- "$@"; }       # chạy lệnh bằng user lập trình (không dùng root để file thuộc đúng chủ)
# mkdir -p tạo cả các thư mục cha; chạy bằng as_user để mọi thư mục thuộc $CLIENT_USER.
as_user mkdir -p "$CLIENT_PROJECT_DIR"
# Môi trường ảo (venv): thư mục .venv chứa Python riêng và các gói riêng của dự án, không lẫn với Python hệ thống
# (Ubuntu 24.04 còn cấm pip cài thẳng vào Python hệ thống). Tên ".venv" là quy ước VS Code tự nhận ra.
if [[ ! -x $CLIENT_PROJECT_DIR/.venv/bin/python ]]; then
  log "Tạo môi trường ảo $CLIENT_PROJECT_DIR/.venv"
  as_user python3 -m venv "$CLIENT_PROJECT_DIR/.venv"
fi
# pip install:  --no-cache-dir không giữ bộ nhớ đệm tải về (đỡ tốn ổ đĩa);  -q chỉ in lỗi;
# nâng pip/wheel trước để cài được các gói mới nhất.
log "Cài gói Python (mất vài phút)..."
as_user "$CLIENT_PROJECT_DIR/.venv/bin/pip" install --no-cache-dir -q --upgrade pip wheel
as_user "$CLIENT_PROJECT_DIR/.venv/bin/pip" install --no-cache-dir -q "${PY_PACKAGES[@]}"

# Chép ứng dụng Streamlit mẫu vào FinalProject/example (cp -n = không ghi đè file bạn đã sửa), cấp quyền chạy cho run.sh.
if [[ ! -e $CLIENT_PROJECT_DIR/example/app.py ]]; then
  as_user mkdir -p "$CLIENT_PROJECT_DIR/example"
  cp -rn "$COMMON_DIR/client/example/." "$CLIENT_PROJECT_DIR/example/"
  chown -R "$CLIENT_USER:$CLIENT_USER" "$CLIENT_PROJECT_DIR/example"
  chmod +x "$CLIENT_PROJECT_DIR/example/run.sh"
fi
# Cho VS Code biết dùng Python trong .venv (không phải chọn tay). settings.json nằm trong .vscode/ của thư mục dự án.
as_user mkdir -p "$CLIENT_PROJECT_DIR/.vscode"
[[ -f $CLIENT_PROJECT_DIR/.vscode/settings.json ]] || as_user tee "$CLIENT_PROJECT_DIR/.vscode/settings.json" >/dev/null <<EOF
{
  "python.defaultInterpreterPath": "$CLIENT_PROJECT_DIR/.venv/bin/python",
  "python.terminal.activateEnvironment": true
}
EOF
# Mỗi lần mở terminal đăng nhập là tự kích hoạt .venv (dòng nằm trong ~/.bashrc, thêm một lần): gõ `python`, `streamlit` là dùng
# đúng bản trong .venv. `source .../activate` đặt PATH và VIRTUAL_ENV của môi trường ảo.
grep -q "cluster-client-venv" "$CLIENT_HOME/.bashrc" 2>/dev/null || \
  echo "[ -f \"$CLIENT_PROJECT_DIR/.venv/bin/activate\" ] && . \"$CLIENT_PROJECT_DIR/.venv/bin/activate\"   # cluster-client-venv" >>"$CLIENT_HOME/.bashrc"

# ---- code-server: VS Code chạy trên máy này, mở bằng trình duyệt (http://localhost:8080 trên PC) ----
# Đây là "VS Code Server" kiểu trình duyệt. Còn nếu bạn dùng VS Code trên PC với Remote-SSH hoặc Dev Containers, VS Code tự cài
# phần "vscode-server" của Microsoft vào máy này ở lần nối đầu tiên (cần sshd + curl/tar: đã có).
if [[ $WITH_CODE_SERVER == 1 ]]; then
  if ! command -v code-server >/dev/null 2>&1; then
    log "Cài code-server $CODE_SERVER_VERSION..."
    # Bộ cài .deb của dự án code-server trên GitHub; tên file có kiến trúc (amd64/arm64). Tìm trong downloads/ trước, không có mới tải.
    get_installer CODE_SERVER "code-server_*_${ARCH_DEB}.deb" '' 's/^code-server_([0-9.]+)_.*\.deb$/\1/p' \
      "code-server_@VERSION@_${ARCH_DEB}.deb" \
      "https://github.com/coder/code-server/releases/download/v@VERSION@/code-server_@VERSION@_${ARCH_DEB}.deb" \
      || die "Không có bộ cài code-server $CODE_SERVER_VERSION (đặt code-server_*_${ARCH_DEB}.deb vào $DOWNLOADS_DIR, hoặc dùng --no-code-server)."
    apt_install "$INSTALLER_FILE"    # apt cài file .deb và tự kéo các gói phụ thuộc
  fi
  # Cấu hình code-server của user (~/.config/code-server/config.yaml):
  #   bind-addr 0.0.0.0:PORT  nghe mọi card mạng để PC truy cập được qua cổng ánh xạ (mặc định chỉ 127.0.0.1);
  #   auth: password          bắt đăng nhập bằng mật khẩu (vì cổng được mở ra PC);
  #   cert: false             không dùng HTTPS tự ký (truy cập qua localhost nên không cần).
  as_user mkdir -p "$CLIENT_HOME/.config/code-server"
  as_user tee "$CLIENT_HOME/.config/code-server/config.yaml" >/dev/null <<EOF
bind-addr: 0.0.0.0:$CODE_SERVER_PORT
auth: password
password: "$CLIENT_PASSWORD"
cert: false
EOF
  chmod 600 "$CLIENT_HOME/.config/code-server/config.yaml"   # có mật khẩu: chỉ chủ đọc được
  # Tiện ích (extension) cho code-server, lấy từ kho Open VSX (kho mở thay cho Marketplace của Microsoft, vốn không cho code-server dùng).
  # ms-python.python = hỗ trợ Python;  ms-toolsai.jupyter = chạy notebook .ipynb. Từng cái thất bại (không có mạng, hoặc không có trên
  # Open VSX) chỉ cảnh báo, không dừng cài đặt: bạn cài tay trong giao diện (Extensions) sau cũng được.
  for ext in ms-python.python ms-toolsai.jupyter; do
    as_user code-server --install-extension "$ext" >/dev/null 2>&1 || warn "Chưa cài được tiện ích $ext cho code-server (cài tay trong giao diện)."
  done
fi

# ---- (tuỳ chọn) VS Code bản có giao diện của Microsoft ----
# Máy chủ/container không có màn hình nên thường KHÔNG cần: dùng VS Code trên PC nối vào bằng Remote-SSH, hoặc code-server ở trên.
if [[ $WITH_VSCODE_DESKTOP == 1 ]]; then
  log "Cài VS Code (kho apt của Microsoft)..."
  curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor -o /usr/share/keyrings/microsoft.gpg
  echo "deb [arch=$ARCH_DEB signed-by=/usr/share/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/code stable main" >/etc/apt/sources.list.d/vscode.list
  APT_UPDATED=0; apt_install code    # đặt lại cờ để apt-get update nạp kho mới
fi

save_env   # lưu cấu hình (tên máy, IP, user, thư mục dự án, cổng...) vào /etc/hadoop-cluster.env cho start-client.sh
log "Xong. Bước tiếp theo:  sudo ./start-client.sh      (bật sshd và code-server)"
log "Dự án: $CLIENT_PROJECT_DIR   |   Ứng dụng mẫu: cd $CLIENT_PROJECT_DIR/example && ./run.sh"
