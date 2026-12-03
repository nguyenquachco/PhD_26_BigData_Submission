#!/usr/bin/env bash
# =============================================================================
# create-cluster.sh - Tạo cả bộ container Ubuntu trần cho cụm (chưa cài gì bên trong).
# Cách dùng: ./create-cluster.sh [số_worker=2]
# Tạo master, worker1..N, postgres, hiveserver2, superset và client (máy lập trình).
# Sau đó vào từng container (docker exec -it TÊN bash) và chạy script cài đặt theo vai trò.
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
NW=${1:-2}   # số worker (mặc định 2)
# PORT_OFFSET: cộng thêm vào các cổng mở ra PC nếu cổng mặc định đang bị chiếm. Ví dụ: PORT_OFFSET=100 ./create-cluster.sh 3
# (HDFS 9970, YARN 8188, JobHistory 19988, HiveServer2 10100/10102, Superset 8189, client: SSH 2322, Streamlit 8601-8610, VS Code 8180).
PO=${PORT_OFFSET:-0}
C="$HERE/create-container.sh"
# Quy ước IP trong mạng 172.30.0.0/24: master .10, worker .11 trở đi, postgres .20, hiveserver2 .30, superset .40, client .50.
# Mỗi container có thư mục trao đổi ../exchange/<tên> (gắn /exchange) và volume dữ liệu: /data/hadoop cho các máy Hadoop/Hive
# (HDFS, YARN, kho dữ liệu Hive), /var/lib/postgresql cho máy postgres (metastore Hive, metadata Superset).
# Chỉ mở cổng web ra máy chủ cho master (HDFS 9870, YARN 8088, JobHistory 19888), hiveserver2 (JDBC 10000, web 10002)
# và superset (8089 trên máy chủ -> 8088 trong container, tránh trùng cổng 8088 của YARN).
# Máy client (nơi lập trình) mở ra PC:
#   2222 -> 22        SSH. Không dùng 22 vì cổng 22 của PC thường đã bị SSH server của chính PC chiếm (nhất là Windows/Linux có sshd);
#   8501-8510         dải cổng Streamlit: mỗi ứng dụng một cổng nên chạy được tối đa 10 ứng dụng cùng lúc. Số cổng trên PC GIỐNG
#                     số cổng trong container (khi PORT_OFFSET=0) để khỏi phải nhớ phép đổi số;
#   8080              code-server (VS Code trên trình duyệt).
# --data /home/ubuntu: volume giữ nguyên thư mục home của user ubuntu (dự án FinalProject, .venv, ~/.config...) khi xoá container.
bash "$C" master      --ip 172.30.0.10 -p $((9870+PO)):9870 -p $((8088+PO)):8088 -p $((19888+PO)):19888 --no-attach
for ((i = 1; i <= NW; i++)); do bash "$C" "worker$i" --ip "172.30.0.$((10 + i))" --no-attach; done
bash "$C" postgres    --ip 172.30.0.20 --data /var/lib/postgresql --no-attach   # CSDL Postgres: giữ /var/lib/postgresql
bash "$C" hiveserver2 --ip 172.30.0.30 -p $((10000+PO)):10000 -p $((10002+PO)):10002 --no-attach
bash "$C" superset    --ip 172.30.0.40 -p $((8089+PO)):8088 --no-attach
bash "$C" client      --ip 172.30.0.50 -p $((2222+PO)):22 -p $((8501+PO))-$((8510+PO)):8501-8510 -p $((8080+PO)):8080 --data /home/ubuntu --no-attach
# docker ps --format 'table ...': liệt kê container đang chạy với các cột tên, trạng thái, cổng.
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
echo "Mở cửa sổ bash từng máy:  docker exec -it master bash   (cd /opt/cluster-scripts)"
