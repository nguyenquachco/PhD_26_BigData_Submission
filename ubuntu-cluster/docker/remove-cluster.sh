#!/usr/bin/env bash
# =============================================================================
# remove-cluster.sh - Xoá các container của cụm. Mặc định GIỮ volume dữ liệu (HDFS, PostgreSQL...) và thư mục /exchange.
# Cách dùng: ./remove-cluster.sh [--purge] [số_worker=2]
#   --purge   xoá luôn volume dữ liệu (MẤT HẾT dữ liệu HDFS/Hive/PostgreSQL; thư mục exchange trên PC vẫn còn)
# =============================================================================
set -euo pipefail
PURGE=0; [[ ${1:-} == --purge ]] && { PURGE=1; shift; }
NW=${1:-2}
names=(master postgres hiveserver2 superset client); for ((i = 1; i <= NW; i++)); do names+=("worker$i"); done
for n in "${names[@]}"; do
  docker rm -f "$n" >/dev/null 2>&1 && echo "Đã xoá container $n" || true      # rm -f: dừng và xoá, bỏ qua nếu không có
  if ((PURGE)); then
    # Volume do create-container.sh đặt tên TÊN_MÁY-<tên thư mục>: tìm theo tiền tố bằng docker volume ls --filter name
    for v in $(docker volume ls -q --filter "name=^$n-"); do docker volume rm "$v" >/dev/null && echo "Đã xoá volume $v"; done
  fi
done
((PURGE)) || echo "Volume dữ liệu được giữ lại. Xem: docker volume ls. Tạo lại cụm bằng create-cluster.sh sẽ dùng lại chúng."
