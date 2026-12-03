# shellcheck shell=bash disable=SC2034,SC2154
# =============================================================================
# lib/ssh.sh - Máy chủ SSH (sshd) và khoá SSH không mật khẩu cho user hadoop.
# Vì sao cần SSH: script start-dfs.sh/start-yarn.sh của Hadoop và việc điều khiển nút từ xa dùng SSH;
# cần đăng nhập giữa các nút mà không hỏi mật khẩu.
# =============================================================================

# setup_sshd: chuẩn bị cấu hình sshd.
#   mkdir /run/sshd          thư mục tách đặc quyền mà sshd bắt buộc phải có (trong container nó chưa tồn tại);
#   mkdir sshd_config.d      thư mục cấu hình bổ sung (Ubuntu 22.04+ nạp mọi *.conf trong đó);
#   ssh-keygen -A            tạo các khoá MÁY (host key) còn thiếu; -A = tạo đủ mọi loại;
#   File 50-hadoop-cluster.conf: PasswordAuthentication yes cho phép đăng nhập bằng mật khẩu (cần cho lần
#   trao đổi khoá đầu tiên ở setup-ssh.sh); PubkeyAuthentication yes cho phép đăng nhập bằng khoá (dùng thường ngày).
setup_sshd() {
  mkdir -p /run/sshd /etc/ssh/sshd_config.d
  ssh-keygen -A >/dev/null
  cat >/etc/ssh/sshd_config.d/50-hadoop-cluster.conf <<'EOF'
PasswordAuthentication yes
PubkeyAuthentication yes
EOF
}

# start_sshd: chạy sshd nếu chưa chạy. Không dùng systemd (container không có) nên gọi thẳng /usr/sbin/sshd,
# nó tự chạy nền (daemonize). `pgrep -x sshd` = tìm tiến trình tên đúng "sshd".
start_sshd() {
  mkdir -p /run/sshd
  pgrep -x sshd >/dev/null 2>&1 || /usr/sbin/sshd
}

# setup_user_ssh USER: tạo cặp khoá ed25519 cho USER và cho phép chính USER đăng nhập vào máy mình
# (ssh localhost) - cần vì start-dfs.sh ssh tới cả máy cục bộ.
#   ssh-keygen -q -t ed25519 -N "" -f FILE : -q im lặng; -t ed25519 loại khoá hiện đại, ngắn và nhanh;
#       -N "" mật khẩu khoá rỗng (để đăng nhập tự động, không hỏi passphrase); -f đường dẫn khoá.
#   authorized_keys: danh sách khoá công khai được phép đăng nhập; thêm khoá của chính mình (nếu chưa có).
#   ~/.ssh/config:  StrictHostKeyChecking accept-new tự chấp nhận khoá máy lần đầu gặp (không hỏi yes/no)
#       nhưng vẫn cảnh báo nếu khoá của máy đã biết thay đổi - cân bằng giữa tiện lợi và an toàn;
#       UserKnownHostsFile nơi lưu khoá máy đã biết.
#   chmod 700 ~/.ssh, 600 authorized_keys/config: sshd từ chối khoá nếu quyền quá rộng.
setup_user_ssh() { # user
  local u=$1 home; home=$(getent passwd "$u" | cut -d: -f6)
  runuser -l "$u" -c '
    set -e; mkdir -p ~/.ssh; chmod 700 ~/.ssh
    [[ -f ~/.ssh/id_ed25519 ]] || ssh-keygen -q -t ed25519 -N "" -f ~/.ssh/id_ed25519
    touch ~/.ssh/authorized_keys
    grep -qxFf ~/.ssh/id_ed25519.pub ~/.ssh/authorized_keys || cat ~/.ssh/id_ed25519.pub >> ~/.ssh/authorized_keys
    printf "Host *\n  StrictHostKeyChecking accept-new\n  UserKnownHostsFile ~/.ssh/known_hosts\n" > ~/.ssh/config
    chmod 600 ~/.ssh/authorized_keys ~/.ssh/config'
  log "Đã tạo khoá SSH cho $u ($home/.ssh/id_ed25519)"
}
