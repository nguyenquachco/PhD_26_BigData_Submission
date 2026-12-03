#!/usr/bin/env bash
# =============================================================================
# create-container.sh - Tạo MỘT container từ image Ubuntu trần, như một máy vừa cài xong hệ điều hành.
#
# Cách dùng:
#   ./create-container.sh TÊN_MÁY [tuỳ chọn]
#   ./create-container.sh master --ip 172.30.0.10 -p 9870:9870 -p 8088:8088 -p 19888:19888
#
# Tuỳ chọn:
#   --ip IP            IP cố định trong mạng Docker (mặc định: Docker tự cấp)
#   --network TÊN      mạng Docker (mặc định hadoopnet), tự tạo nếu chưa có
#   --subnet CIDR      dải mạng khi tạo mạng (mặc định 172.30.0.0/24)
#   --image IMAGE      image dùng (mặc định ubuntu-base:24.04)
#   -p H:C             mở cổng ra máy chủ (dùng nhiều lần)
#   --memory SIZE      giới hạn RAM, ví dụ 4g
#   --scripts DIR      thư mục script sẽ chép vào container (mặc định ../scripts)
#   --share-root DIR   thư mục trên PC chứa các thư mục trao đổi file; container nhận DIR/TÊN_MÁY gắn vào /exchange
#                      (mặc định ../exchange cạnh thư mục docker)
#   --data PATH        thư mục TRONG container cần giữ dữ liệu khi xoá container; lưu bằng volume Docker TÊN_MÁY-<tên>
#                      (dùng nhiều lần). Mặc định nếu không nêu: /data/hadoop (HDFS, YARN, kho dữ liệu Hive).
#                      Máy postgres nên dùng:  --data /var/lib/postgresql
#                      Máy client nên dùng:    --data /home/ubuntu  (giữ dự án, .venv, cấu hình của user ubuntu)
#   --no-attach        tạo xong không mở cửa sổ bash
#   (-p cũng nhận dải cổng, vd. -p 8501-8510:8501-8510 cho client: mỗi ứng dụng Streamlit một cổng)
#
# Container chạy với -dit (nền + terminal tương tác) nên tiến trình bash không thoát: đóng cửa sổ
# hoặc gõ exit trong phiên `docker exec` không làm container tắt. Mở lại bất cứ lúc nào bằng:
#   docker exec -it TÊN_MÁY bash
# =============================================================================
set -euo pipefail   # thoát khi lệnh lỗi / biến chưa đặt / lỗi trong đường ống
# HERE = thư mục chứa script này (đường dẫn tuyệt đối, đi qua symlink)
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
# Bắt buộc có tên máy là đối số đầu tiên (không được bắt đầu bằng '-'); không có thì in phần trợ giúp ở đầu file (dòng 2-28).
[[ $# -ge 1 && $1 != -* ]] || { sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
NAME=$1; shift   # NAME vừa là tên container vừa là hostname (tên máy) bên trong
IP=""; NETWORK=hadoopnet; SUBNET=172.30.0.0/24; IMAGE=ubuntu-base:24.04; MEMORY=""
SCRIPTS="$HERE/../scripts"; ATTACH=1; PORTS=()
SHARE_ROOT="$HERE/../exchange"; DATA_DIRS=()
# Đọc các tuỳ chọn: mỗi cờ có giá trị thì `shift 2` (bỏ cả cờ lẫn giá trị).
# PORTS là mảng nên giữ nguyên từng cặp "-p H:C" khi truyền cho docker.
while (($#)); do
  case $1 in
    --ip) IP=$2; shift 2 ;;
    --network) NETWORK=$2; shift 2 ;;
    --subnet) SUBNET=$2; shift 2 ;;
    --image) IMAGE=$2; shift 2 ;;
    -p|--publish) PORTS+=(-p "$2"); shift 2 ;;
    --memory) MEMORY=$2; shift 2 ;;
    --scripts) SCRIPTS=$2; shift 2 ;;
    --share-root) SHARE_ROOT=$2; shift 2 ;;
    --data) DATA_DIRS+=("$2"); shift 2 ;;
    --no-attach) ATTACH=0; shift ;;
    *) echo "Tham số không hợp lệ: $1" >&2; exit 1 ;;
  esac
done
SCRIPTS="$(cd "$SCRIPTS" && pwd)"       # đổi sang đường dẫn tuyệt đối (docker -v yêu cầu đường dẫn tuyệt đối)
mkdir -p "$SCRIPTS/downloads"          # bảo đảm thư mục bộ cài tồn tại để gắn vào container
# Thư mục trao đổi file giữa PC và container này: DIR/TÊN_MÁY (tạo nếu chưa có), đổi sang đường dẫn tuyệt đối.
mkdir -p "$SHARE_ROOT/$NAME"; SHARE_DIR="$(cd "$SHARE_ROOT/$NAME" && pwd)"
# Không nêu --data thì giữ dữ liệu Hadoop (HDFS, YARN, kho dữ liệu Hive nằm trên HDFS).
[[ ${#DATA_DIRS[@]} -gt 0 ]] || DATA_DIRS=(/data/hadoop)

# Kiểm tra trước khi tạo: image đã có chưa; mạng đã có chưa (chưa thì tạo); tên container đã bị dùng chưa.
#   docker ... inspect trả mã lỗi nếu đối tượng không tồn tại; >/dev/null 2>&1 giấu kết quả, chỉ dùng mã trả về.
#   docker network create --subnet CIDR: tạo mạng bridge riêng với dải IP chỉ định để gán IP cố định được
#   (mạng mặc định của Docker không cho chọn IP và không phân giải tên container).
docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "Chưa có image $IMAGE. Chạy ./build-image.sh trước."; exit 1; }
docker network inspect "$NETWORK" >/dev/null 2>&1 || { echo "Tạo mạng $NETWORK ($SUBNET)"; docker network create --subnet "$SUBNET" "$NETWORK" >/dev/null; }
docker container inspect "$NAME" >/dev/null 2>&1 && { echo "Container $NAME đã tồn tại. Xoá bằng: docker rm -f $NAME"; exit 1; }

# Các tham số của `docker run`:
#   -d   chạy nền (detached);  -i giữ STDIN mở;  -t cấp terminal ảo (pseudo-TTY).
#        Ghép -dit để tiến trình bash CÓ terminal và STDIN nên không thoát ngay => container sống mãi, vào lại bằng docker exec.
#   --name NAME        tên container;
#   --hostname NAME    tên máy bên trong container (script cài đặt cần tên này khớp với /etc/hosts);
#   --network NET      gắn vào mạng riêng của cụm;
#   --restart unless-stopped  tự bật lại khi Docker/máy khởi động lại, trừ khi bạn chủ động docker stop;
#   -v HOST:CONTAINER  gắn thư mục bộ cài trên máy chủ vào container: các container dùng CHUNG một bản tải, không tải lại;
#   --ip IP            IP cố định trong mạng (chỉ dùng được với mạng tự tạo có --subnet);
#   --memory SIZE      giới hạn RAM của container;
#   -p HOST:CONTAINER  ánh xạ cổng để mở giao diện web từ trình duyệt trên máy chủ.
# Hai loại volume gắn vào mỗi container:
#   (1) bind mount  PC_DIR:/exchange  = thư mục THẬT trên PC, hai chiều: file bạn chép vào thư mục này trên PC thấy ngay
#       trong container ở /exchange và ngược lại (dùng để đưa dữ liệu vào, lấy kết quả ra). Trên Linux, file do container
#       (root) tạo ra thuộc quyền root trên PC; Windows/Mac Docker Desktop tự xử lý quyền.
#   (2) named volume  TÊN_MÁY-<tên>:ĐƯỜNG_DẪN  = vùng lưu trữ do Docker quản lý (nằm ngoài container). Xoá container
#       (docker rm) KHÔNG làm mất volume; tạo lại container cùng tên với cùng volume là thấy lại dữ liệu cũ.
#       Chỉ lệnh `docker volume rm` (hoặc remove-cluster.sh --purge) mới xoá dữ liệu. Chọn named volume thay vì bind mount
#       cho CSDL/HDFS vì nhanh hơn và tránh lỗi quyền/đường dẫn của Windows (PostgreSQL không chạy ổn trên bind mount Windows).
args=(-dit --name "$NAME" --hostname "$NAME" --network "$NETWORK" --restart unless-stopped
      -v "$SCRIPTS/downloads:/opt/cluster-scripts/downloads"
      -v "$SHARE_DIR:/exchange")
for d in "${DATA_DIRS[@]}"; do
  vol="$NAME-$(basename "$d")"            # ví dụ master-hadoop, postgres-postgresql (basename = tên thư mục cuối)
  args+=(-v "$vol:$d")
  docker volume inspect "$vol" >/dev/null 2>&1 && echo "Dùng lại volume dữ liệu cũ: $vol -> $d"
done
[[ -z $IP ]] || args+=(--ip "$IP")
[[ -z $MEMORY ]] || args+=(--memory "$MEMORY")
# Nếu docker run lỗi (thường do cổng -p đã bị chương trình khác trên PC chiếm) thì container có thể đã được tạo nửa chừng
# (trạng thái Created): xoá nó đi để lần chạy lại không báo "đã tồn tại", rồi in gợi ý.
if ! docker run "${args[@]}" ${PORTS[@]+"${PORTS[@]}"} "$IMAGE" bash >/dev/null; then
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  echo "Không tạo được container $NAME. Nếu lỗi 'ports are not available': cổng trên PC đang bị dùng; tìm bằng" >&2
  echo "  docker ps --format '{{.Names}} {{.Ports}}' | grep <cổng>    (hoặc đổi cổng PC: -p <cổng khác>:<cổng container>)" >&2
  exit 1
fi

# Chép script vào container: tar đóng gói thư mục scripts (trừ downloads vì đã gắn chung) rồi truyền qua đường ống
# vào `docker exec -i` để giải nén bên trong. Cách này không cần `docker cp` hay thư mục chia sẻ.
#   tar -C DIR  chuyển vào DIR trước khi đóng gói;  --exclude  bỏ qua;  -cf -  tạo gói ra stdout;  -xf -  giải gói từ stdin;
#   chmod +x  cấp quyền chạy cho các file .sh (Windows/bind-mount có thể làm mất quyền chạy).
tar -C "$SCRIPTS" --exclude=./downloads -cf - . | docker exec -i "$NAME" bash -c 'mkdir -p /opt/cluster-scripts && tar -xf - -C /opt/cluster-scripts && chmod +x /opt/cluster-scripts/*.sh'
# Đưa /opt/cluster-scripts vào PATH ngay từ khi tạo container: sau khi vào máy (kể cả bằng root) chỉ cần gõ tên script (vd. setup-master.sh).
#   Có thêm lớp thứ ba: ENV PATH trong Dockerfile.ubuntu-base (cho image dựng từ bản mới); hai dòng dưới bảo đảm image cũ cũng chạy được.
#   /etc/profile.d/*.sh được nạp cho shell đăng nhập; dòng thêm vào /etc/bash.bashrc để cả `docker exec -it ... bash` (không đăng nhập) cũng có.
docker exec "$NAME" bash -c 'printf "export PATH=/opt/cluster-scripts:\$PATH\n" > /etc/profile.d/cluster-scripts.sh; grep -q cluster-scripts.sh /etc/bash.bashrc || echo "[ -f /etc/profile.d/cluster-scripts.sh ] && . /etc/profile.d/cluster-scripts.sh" >> /etc/bash.bashrc'
# docker inspect -f '{{... lấy đúng một trường (IP trong mạng NETWORK) bằng Go template.
echo "Thư mục trao đổi: $SHARE_DIR  <->  /exchange trong container. Volume dữ liệu: ${DATA_DIRS[*]}"
echo "Đã tạo container '$NAME' (IP: $(docker inspect -f "{{(index .NetworkSettings.Networks \"$NETWORK\").IPAddress}}" "$NAME"))."
echo "Script nằm ở /opt/cluster-scripts (đã có trong PATH, mở shell mới): chỉ cần gõ, ví dụ: setup-master.sh"
# docker exec -it -w DIR: mở một phiên bash MỚI trong container, thư mục làm việc là DIR. Thoát phiên này không tắt container.
if [[ $ATTACH == 1 ]]; then exec docker exec -it -w /opt/cluster-scripts "$NAME" bash; fi
