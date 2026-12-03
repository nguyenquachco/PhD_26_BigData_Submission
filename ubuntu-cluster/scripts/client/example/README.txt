Ứng dụng web mẫu (Streamlit) - thư mục example
==============================================
app.py                 trang chính: tab 1 tạo/vẽ dữ liệu, tab 2 truy vấn Hive
pages/1_Tai_len_tep.py trang con: chọn tệp trên PC, lưu vào client, đẩy lên HDFS
.streamlit/config.toml cấu hình (giới hạn tải lên 2 GB, nghe 0.0.0.0, không gửi thống kê)
run.sh                 chạy/tắt ứng dụng trên nền
requirements.txt       thư viện cần có

Chạy (KHÔNG tự chạy khi bật máy). Trong container client, với user ubuntu:

  cd ~/Documents/PhD/Study/2026-2027/BigData/FinalProject/example
  ./run.sh                    # cổng 8501  -> trên PC mở http://localhost:8501
  ./run.sh app.py 8502        # thêm ứng dụng thứ hai ở cổng 8502 ...  (dải 8501-8510)
  ./run.sh stop 8501          # tắt

Hoặc chạy "thủ công", thấy log ngay trên màn hình, Ctrl+C để tắt:

  cd ~/Documents/PhD/Study/2026-2027/BigData/FinalProject
  source .venv/bin/activate
  cd example
  streamlit run app.py --server.port 8501 --server.address 0.0.0.0
