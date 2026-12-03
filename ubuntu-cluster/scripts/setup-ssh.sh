#!/usr/bin/env bash
# =============================================================================
# setup-ssh.sh - Tạo kênh SSH không mật khẩu từ nút này tới các nút khác (user hadoop).
# Dùng khi muốn chạy start-dfs.sh / start-yarn.sh hoặc ssh giữa các nút.
# Cách dùng:  sudo ./setup-ssh.sh [--peers "master,worker1,worker2"]
# Mặc định peers = master + toàn bộ worker + chính nó. Cần sshd đang chạy ở các nút kia
# và mật khẩu user hadoop (mặc định "hadoop", đổi bằng --hadoop-password).
# =============================================================================
set -Eeuo pipefail
ROLE=ssh
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"

PEERS=""   # danh sách nút đích, cách nhau dấu phẩy; rỗng = master + mọi worker
role_option() { case $1 in --peers) _need_val "$@"; PEERS=$2; ROLE_SHIFT=2 ;; *) return 1 ;; esac; }
usage() { echo "Tạo SSH không mật khẩu cho user $HADOOP_USER. Cách dùng: sudo $0 [--peers a,b,c]"; usage_common; }

require_root "$@"
load_env             # lấy danh sách worker và mật khẩu hadoop đã lưu lúc setup
parse_args "$@"
ensure_hosts         # bảo đảm phân giải được tên các nút
start_sshd           # sshd cục bộ phải chạy để các nút khác ssh vào được
setup_user_ssh "$HADOOP_USER"   # tạo khoá ed25519 của user hadoop (nếu chưa có)

[[ -n $PEERS ]] || PEERS="$MASTER_HOST,$(worker_names | paste -sd, -)"
ok=0; fail=0
# read -ra: tách chuỗi theo IFS=',' thành mảng list (-r: không xử lý dấu gạch ngược, -a: ghi vào mảng).
IFS=',' read -ra list <<<"$PEERS"
for peer in "${list[@]}"; do
  [[ -n $peer ]] || continue
  # Chờ tối đa 10 giây cổng 22 (SSH) của nút đích; nút chưa lên thì bỏ qua, chạy lại sau.
  if ! wait_tcp "$peer" 22 10; then warn "Không kết nối được $peer:22 (bỏ qua; chạy lại sau khi nút đó sẵn sàng)"; ((fail++)) || true; continue; fi
  # ssh-copy-id: chép khoá công khai của mình vào ~/.ssh/authorized_keys của user trên nút đích để lần sau đăng nhập không cần mật khẩu.
  #   sshpass -p MK              đưa mật khẩu cho ssh (chỉ dùng lần đầu này; ssh thường không cho nhập mật khẩu từ script);
  #   -o StrictHostKeyChecking=accept-new   tự chấp nhận khoá máy lần đầu, không hỏi yes/no;
  #   -i ~/.ssh/id_ed25519.pub   khoá công khai cần chép.
  # ((ok++)) || true: ((...)) trả mã 1 khi giá trị bằng 0 nên cần `|| true` để set -e không dừng script.
  if run_as "$HADOOP_USER" "sshpass -p '$HADOOP_PASSWORD' ssh-copy-id -o StrictHostKeyChecking=accept-new -i ~/.ssh/id_ed25519.pub $HADOOP_USER@$peer" >/dev/null 2>&1; then
    log "SSH không mật khẩu: $HADOOP_USER -> $peer"; ((ok++)) || true
  else
    warn "Không copy được khoá tới $peer (sai mật khẩu --hadoop-password?)"; ((fail++)) || true
  fi
done
log "Hoàn tất: $ok nút thành công, $fail nút lỗi. Thử: su - $HADOOP_USER -c 'ssh $MASTER_HOST hostname'"
