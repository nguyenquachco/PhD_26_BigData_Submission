#!/usr/bin/env bash
# Dựng image Ubuntu trần.  Cách dùng: ./build-image.sh [phiên_bản_ubuntu=24.04] [tên_image=ubuntu-base]
# set -e thoát khi lệnh lỗi; -u biến chưa đặt là lỗi; -o pipefail lỗi trong đường ống được báo.
set -euo pipefail
# Chuyển vào thư mục chứa script này để docker build tìm thấy Dockerfile.ubuntu-base dù chạy từ đâu.
cd "$(dirname "$(readlink -f "$0")")"
VER=${1:-24.04}; NAME=${2:-ubuntu-base}   # đối số 1 = phiên bản Ubuntu, đối số 2 = tên image; có mặc định
# docker build:
#   --build-arg K=V   truyền giá trị cho ARG trong Dockerfile (phiên bản Ubuntu);
#   -f FILE           dùng Dockerfile có tên này (tên không phải mặc định "Dockerfile");
#   -t TÊN:THẺ        đặt tên và thẻ (tag) cho image, ví dụ ubuntu-base:24.04;
#   .                 "ngữ cảnh build" = thư mục hiện tại (file ở đây có thể được COPY vào image; ở image này không dùng).
docker build --build-arg "UBUNTU_VERSION=$VER" -f Dockerfile.ubuntu-base -t "$NAME:$VER" .
echo "Đã tạo image $NAME:$VER"
docker image ls   # liệt kê image cùng tên để xác nhận đã tạo "$NAME"
