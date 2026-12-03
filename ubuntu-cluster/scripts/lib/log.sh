# shellcheck shell=bash disable=SC2034,SC2154
# =============================================================================
# lib/log.sh - Ghi log có màu, bắt lỗi chung và tự nâng quyền root.
# (File được source từ common.sh; không chạy trực tiếp.)
# =============================================================================

# Ba hàm ghi log. ${ROLE:-cluster}: tên vai trò của script (master, worker...), mặc định "cluster".
#   printf '\033[1;32m' ... '\033[0m' : mã màu ANSI. 1 = đậm; 32/33/31 = xanh lá/vàng/đỏ; 0m = trả về màu thường.
#   "$*" : ghép mọi đối số thành một chuỗi.
#   >&2  : cảnh báo/lỗi in ra stderr (luồng lỗi), để không lẫn vào kết quả của lệnh được pipe.
log()  { printf '\033[1;32m[%s]\033[0m %s\n' "${ROLE:-cluster}" "$*"; }
warn() { printf '\033[1;33m[%s] CẢNH BÁO:\033[0m %s\n' "${ROLE:-cluster}" "$*" >&2; }
# die: in lỗi rồi thoát với mã 1 (mã khác 0 = thất bại).
die()  { printf '\033[1;31m[%s] LỖI:\033[0m %s\n' "${ROLE:-cluster}" "$*" >&2; exit 1; }

# trap ... ERR: khi BẤT KỲ lệnh nào trả mã lỗi (và không nằm trong if/||), in dòng và lệnh gây lỗi
# rồi dừng. Kết hợp với `set -Eeuo pipefail` ở đầu script vai trò:
#   -E : trap ERR cũng có hiệu lực bên trong hàm;  -e : thoát khi lệnh lỗi;
#   -u : dùng biến chưa đặt là lỗi;  -o pipefail : pipeline lỗi nếu BẤT KỲ lệnh nào trong đó lỗi.
trap 'die "Dừng ở dòng ${LINENO} (lệnh: ${BASH_COMMAND})"' ERR

# require_root "$@": bảo đảm script chạy bằng root (cần để cài gói, tạo user, sửa /etc).
#  - Duyệt qua đối số để xử lý -h/--help NGAY, trước khi đòi root (xem trợ giúp không cần sudo).
#    `usage` là hàm do script vai trò định nghĩa.
#  - Nếu chưa là root: chạy lại chính script bằng sudo.
#      sudo -E        : giữ nguyên biến môi trường (để các biến như HADOOP_VERSION=... còn hiệu lực);
#      readlink -f $0 : đường dẫn tuyệt đối thật của script (đi qua symlink);
#      exec           : thay tiến trình hiện tại bằng sudo (không để lại tiến trình cha thừa).
require_root() {
  local a; for a in "$@"; do [[ $a == -h || $a == --help ]] && { usage; exit 0; }; done
  [[ $EUID -eq 0 ]] && return 0
  command -v sudo >/dev/null 2>&1 || die "Cần chạy bằng root (hoặc cài sudo)."
  exec sudo -E bash "$(readlink -f "$0")" "$@"
}
