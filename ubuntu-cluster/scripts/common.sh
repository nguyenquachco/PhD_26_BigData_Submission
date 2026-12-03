#!/usr/bin/env bash
# shellcheck shell=bash disable=SC2034
# =============================================================================
# common.sh - điểm vào của thư viện dùng chung cho các script vai trò (setup-*.sh, start-*.sh).
#
# File này KHÔNG chạy trực tiếp; nó được `source` từ các script vai trò. Nó chỉ làm 2 việc:
#   (1) khai báo các GIÁ TRỊ MẶC ĐỊNH (đường dẫn, địa chỉ mạng của cụm, tài nguyên YARN...);
#   (2) nạp (source) các module chức năng trong thư mục lib/, mỗi module một nhiệm vụ:
#         lib/log.sh        ghi log, bắt lỗi, tự nâng quyền root
#         lib/args.sh       đọc tham số dòng lệnh, nạp cấu hình đã lưu
#         lib/network.sh    tên máy, IP, /etc/hosts, IP tĩnh (netplan)
#         lib/system.sh     gói apt, user, PATH (kể cả sudo), chờ cổng, lưu cấu hình
#         lib/ssh.sh        máy chủ SSH và khoá SSH không mật khẩu
#         lib/download.sh   tìm bộ cài trong downloads/ hoặc tải về, giải nén, cài từng phần mềm
#         lib/hadoop-conf.sh ghi các file cấu hình Hadoop (*.xml, hadoop-env.sh)
#         lib/daemon.sh     bật/tắt/kiểm tra tiến trình (daemon)
#
# Chỉ cần Ubuntu + bash + mạng, không phụ thuộc Docker hay phần mềm cài sẵn.
#
# Thứ tự ưu tiên giá trị cấu hình (cao -> thấp):
#   1) tham số dòng lệnh (--master-ip ...)   2) biến môi trường   3) giá trị đã lưu ở lần setup
#   trước (/etc/hadoop-cluster.env, chỉ với script start-*)   4) mặc định trong file này.
# Cơ chế: mỗi mặc định viết dạng  : "${BIẾN:=giá_trị}"  nghĩa là "nếu BIẾN chưa có giá trị
# (chưa được đặt từ môi trường) thì gán giá_trị". Dấu `:` là lệnh rỗng, chỉ để bash tính biểu thức.
# =============================================================================

# Chống nạp 2 lần: nếu biến cờ đã có thì thoát ngay (`return` vì file đang được source).
[[ -n "${_CLUSTER_COMMON_LOADED:-}" ]] && return 0
_CLUSTER_COMMON_LOADED=1

# Thư mục chứa common.sh (đường dẫn tuyệt đối).
#   BASH_SOURCE[0] = đường dẫn file đang chạy (đúng cả khi được source, khác với $0);
#   dirname lấy phần thư mục; `cd ... && pwd` đổi sang đường dẫn tuyệt đối đã chuẩn hoá.
COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# noninteractive: apt/dpkg không được hỏi người dùng (vd. chọn múi giờ) vì script chạy tự động.
export DEBIAN_FRONTEND=noninteractive

# ---- Đường dẫn (có thể ghi đè bằng biến môi trường, hữu ích khi thử nghiệm) ----
: "${ENV_FILE:=/etc/hadoop-cluster.env}"          # cấu hình cụm đã lưu (KHÔNG chứa mật khẩu) để start-*.sh đọc lại
: "${SECRETS_FILE:=/etc/hadoop-cluster.secrets}"  # mật khẩu, tách riêng và chỉ root đọc được (chmod 600)
: "${HOSTS_FILE:=/etc/hosts}"                     # file ánh xạ tên máy -> IP
: "${PROFILE_FILE:=/etc/profile.d/zz-hadoop-cluster.sh}"  # nạp PATH cho shell đăng nhập; tiền tố "zz-" để chạy SAU các file
                                                          # profile.d khác (nếu không, `yarn` của Node.js có thể đè lên `yarn` của Hadoop)
: "${INSTALL_ROOT:=/opt}"                         # nơi giải nén phần mềm (/opt là chỗ quy ước cho phần mềm cài thêm)
: "${DATA_ROOT:=/data/hadoop}"                    # dữ liệu HDFS/YARN (tách khỏi /opt để dễ gắn ổ đĩa/volume riêng)
: "${LOG_ROOT:=/var/log/hadoop-cluster}"          # log mọi thành phần (/var/log là chỗ quy ước cho log)
: "${DOWNLOADS_DIR:=$COMMON_DIR/downloads}"       # thư mục chứa bộ cài, nằm cạnh script (cho phép cài offline)
: "${HADOOP_USER:=hadoop}"                        # user hệ điều hành chạy mọi daemon Hadoop/Hive (không chạy bằng root)

# ---- Mặc định mạng của cụm (mạng nội bộ 172.30.0.0/24) ----
# Định dạng "tên=ip,tên=ip" cho danh sách để truyền được qua một tham số duy nhất.
: "${MASTER_HOST:=master}";        : "${MASTER_IP:=172.30.0.10}"
: "${WORKERS:=worker1=172.30.0.11,worker2=172.30.0.12}"   # dạng tên=ip,tên=ip
: "${POSTGRES_HOST:=postgres}";    : "${POSTGRES_IP:=172.30.0.20}"
: "${HIVE_HOST:=hiveserver2}";     : "${HIVE_IP:=172.30.0.30}"
: "${SUPERSET_HOST:=superset}";    : "${SUPERSET_IP:=172.30.0.40}"
: "${CLIENT_HOST:=client}";        : "${CLIENT_IP:=172.30.0.50}"      # máy khách: nơi lập trình Python/Streamlit, nối vào cụm (không chạy dịch vụ Hadoop)
: "${EXTRA_HOSTS:=}"                                       # dạng ip=tên,ip=tên (máy ngoài cụm muốn thêm vào /etc/hosts)
: "${HADOOP_PASSWORD:=hadoop}"                             # mật khẩu user hadoop, chỉ dùng để trao đổi khoá SSH lần đầu (setup-ssh.sh)
# Tài nguyên YARN mỗi worker: 3072 MB RAM và 4 vcore. Chọn vừa phải để 1 máy/container cỡ 4 GB
# vẫn chạy được MapReduce/Tez; có thể tăng bằng --yarn-mem/--yarn-vcores khi máy mạnh hơn.
: "${YARN_MEM_MB:=3072}"; : "${YARN_VCORES:=4}"
# Dùng khi đặt IP tĩnh bằng netplan: độ dài tiền tố mạng (/24 = 255.255.255.0), cổng mặc định,
# card mạng (để trống = tự dò), DNS (1.1.1.1 của Cloudflare và 8.8.8.8 của Google).
: "${NET_PREFIX:=24}"; : "${NET_GATEWAY:=}"; : "${NET_IFACE:=}"; : "${NET_DNS:=1.1.1.1,8.8.8.8}"
SET_STATIC_IP=0   # 0 = không đụng tới cấu hình mạng; --set-static-ip đổi thành 1
ACTION=""         # start|stop|status|restart (do parse_args điền cho script start-*)

# ---- Kiến trúc CPU: quyết định tên gói/bộ cài tải về ----
#   ARCH_DEB    : tên kiến trúc theo Debian/Ubuntu (dùng cho đường dẫn openjdk-*-<arch>)
#   JARCH       : tên kiến trúc theo Adoptium (x64/aarch64) khi tải JDK
#   ARCH_SUFFIX : hậu tố tên file của Hadoop (bản ARM có thêm "-aarch64")
case "$(uname -m)" in    # uname -m = kiến trúc phần cứng
  x86_64)  ARCH_DEB=amd64; JARCH=x64;     ARCH_SUFFIX="" ;;
  aarch64) ARCH_DEB=arm64; JARCH=aarch64; ARCH_SUFFIX="-aarch64" ;;
  *) ARCH_DEB=$(uname -m); JARCH=$(uname -m); ARCH_SUFFIX="" ;;
esac

# ---- Nạp các module chức năng ----
# Thứ tự quan trọng: các biến mặc định ở trên phải có TRƯỚC khi module dùng chúng, và
# log.sh phải nạp đầu tiên vì mọi module khác gọi log/warn/die.
# shellcheck source=lib/log.sh
source "$COMMON_DIR/lib/log.sh"
# shellcheck source=lib/args.sh
source "$COMMON_DIR/lib/args.sh"
# shellcheck source=lib/network.sh
source "$COMMON_DIR/lib/network.sh"
# shellcheck source=lib/system.sh
source "$COMMON_DIR/lib/system.sh"
# shellcheck source=lib/ssh.sh
source "$COMMON_DIR/lib/ssh.sh"
# shellcheck source=lib/download.sh
source "$COMMON_DIR/lib/download.sh"
# shellcheck source=lib/hadoop-conf.sh
source "$COMMON_DIR/lib/hadoop-conf.sh"
# shellcheck source=lib/daemon.sh
source "$COMMON_DIR/lib/daemon.sh"
