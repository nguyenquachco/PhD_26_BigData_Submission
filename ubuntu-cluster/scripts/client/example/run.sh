#!/usr/bin/env bash
# =============================================================================
# run.sh - Chạy một ứng dụng Streamlit TRÊN NỀN (không tự chạy khi khởi động máy; bạn gõ khi cần).
# Cách dùng:   ./run.sh [file.py=app.py] [cổng=8501]      (tắt: ./run.sh stop [cổng])
#   ./run.sh                    chạy app.py ở cổng 8501  ->  PC mở http://localhost:8501
#   ./run.sh app.py 8502        chạy cùng lúc một ứng dụng thứ hai ở cổng 8502 (mỗi cổng một tiến trình)
#   ./run.sh stop 8501          tắt ứng dụng đang chạy ở cổng 8501
# Dải cổng 8501-8510 đã được ánh xạ sang PC (xem docker/create-cluster.sh); ngoài dải này PC không mở được.
# =============================================================================
set -euo pipefail
# Thư mục chứa run.sh (đường dẫn tuyệt đối). Streamlit đọc .streamlit/config.toml và pages/ theo thư mục chạy.
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
# .venv nằm ở FinalProject/.venv, cách hai cấp: example -> FinalProject.
VENV="$HERE/../.venv"

if [[ ${1:-} == stop ]]; then
  PORT=${2:-8501}
  # pkill -f REGEX: kết thúc tiến trình có dòng lệnh khớp; ghép cả "--server.port N" để chỉ tắt đúng ứng dụng ở cổng đó.
  pkill -f "streamlit run .*--server.port $PORT" && echo "Đã tắt ứng dụng ở cổng $PORT" || echo "Không có ứng dụng nào ở cổng $PORT"
  exit 0
fi
APP=${1:-app.py}; PORT=${2:-8501}
LOG="$HERE/streamlit-$PORT.log"
cd "$HERE"
# setsid nohup ... &   chạy tách khỏi terminal: đóng cửa sổ/SSH vẫn không tắt ứng dụng. Log ghi vào streamlit-<cổng>.log.
# </dev/null            không giữ đầu vào của terminal.
# --server.port         cổng web;  --server.address 0.0.0.0 nghe mọi card mạng (xem .streamlit/config.toml).
setsid nohup "$VENV/bin/streamlit" run "$APP" --server.port "$PORT" --server.address 0.0.0.0 >"$LOG" 2>&1 </dev/null &
echo "Đã chạy $APP ở cổng $PORT (log: $LOG)."
echo "Mở trên PC: http://localhost:$PORT   (trang con: http://localhost:$PORT/Tai_len_tep)"
