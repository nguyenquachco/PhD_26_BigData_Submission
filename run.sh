#!/usr/bin/env bash
# =============================================================================
# run.sh - Chạy ứng dụng Streamlit streamlit_app.py ở chế độ "foreground" (log hiện ngay trên màn hình).
# Bấm Ctrl+C để tắt ứng dụng và quay về dấu nhắc bash.
#
# Cách dùng (trong container client):
#   ./run.sh            chạy ở cổng 8501  -> trên PC mở http://localhost:8501
#   ./run.sh 8502       chạy ở cổng khác (dải cổng 8501-8510 đã được ánh xạ sang PC)
# =============================================================================
set -euo pipefail

# Thư mục chứa run.sh = thư mục dự án (đọc được .streamlit/config.toml và import hive_utils.py từ đây)
cd "$(dirname "$(readlink -f "$0")")"

PORT="${1:-8501}"

# `exec` thay tiến trình bash bằng streamlit nên Ctrl+C gửi thẳng tới Streamlit và tắt sạch.
exec .venv/bin/streamlit run streamlit_app.py --server.port "$PORT" --server.address 0.0.0.0
