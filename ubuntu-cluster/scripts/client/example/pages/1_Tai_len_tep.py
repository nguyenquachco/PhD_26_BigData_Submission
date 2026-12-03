# =============================================================================
# pages/1_Tai_len_tep.py - Trang con: chọn tệp trên máy bạn (PC) rồi gửi về máy client này,
# tuỳ chọn đẩy tiếp lên HDFS. Streamlit tự biến mọi file *.py trong thư mục pages/ thành một trang;
# số đầu tên file ("1_") chỉ quyết định thứ tự trong menu, tên trang và địa chỉ lấy từ phần còn lại
# ("Tai len tep"; địa chỉ http://localhost:8501/Tai_len_tep).
# =============================================================================
import os
from pathlib import Path

import pandas as pd
import streamlit as st

st.set_page_config(page_title="Tải lên tệp", layout="wide")
st.title("Tải tệp từ máy bạn lên client (và HDFS)")

# Thư mục lưu tệp: example/uploads, nằm cạnh app.py. parents[1] = thư mục cha của pages/.
# resolve() đổi sang đường dẫn tuyệt đối để đúng dù chạy từ thư mục nào.
UPLOAD_DIR = Path(__file__).resolve().parents[1] / "uploads"
UPLOAD_DIR.mkdir(exist_ok=True)

# st.file_uploader: hộp chọn/kéo thả tệp. Trình duyệt gửi tệp lên máy chủ Streamlit và trả về đối tượng giống file.
# Giới hạn kích thước mỗi tệp đặt ở .streamlit/config.toml (server.maxUploadSize, đơn vị MB).
f = st.file_uploader("Chọn một tệp (CSV, TXT, ...)")
if f is not None:
    st.write(f"**{f.name}** - {f.size / 1_048_576:.2f} MB")
    if f.name.lower().endswith(".csv"):
        # Xem trước 10 dòng đầu; f.seek(0) đưa con trỏ đọc về đầu tệp để lần đọc sau (lưu tệp) không bị rỗng.
        st.dataframe(pd.read_csv(f, nrows=10))
        f.seek(0)

    if st.button("Lưu vào thư mục uploads của client"):
        # Path(f.name).name bỏ mọi thành phần đường dẫn trong tên (chống tên kiểu ../../etc/passwd).
        dest = UPLOAD_DIR / Path(f.name).name
        # Ghi từng khối 8 MB thay vì đọc cả tệp vào RAM một lần: tệp lớn không làm tràn bộ nhớ.
        with open(dest, "wb") as out:
            while chunk := f.read(8 * 1024 * 1024):
                out.write(chunk)
        st.success(f"Đã lưu: {dest}")

    with st.expander("Đẩy tiếp lên HDFS (qua WebHDFS)"):
        # WebHDFS = giao diện HTTP của HDFS, cổng 9870 trên master; thư viện `hdfs` dùng nó nên client không cần cài Hadoop.
        nn = st.text_input("NameNode (WebHDFS)", f"http://{os.environ.get('MASTER_HOST', 'master')}:9870")
        target = st.text_input("Thư mục HDFS đích", "/user/hadoop/uploads")
        if st.button("Tải lên HDFS"):
            try:
                from hdfs import InsecureClient   # InsecureClient: không xác thực Kerberos (cụm học tập), chỉ khai tên người dùng
                cli = InsecureClient(nn, user="hadoop")
                cli.makedirs(target)
                f.seek(0)
                cli.write(f"{target}/{Path(f.name).name}", data=f, overwrite=True)
                st.success(f"Đã ghi {target}/{f.name}")
            except Exception as e:
                st.error(f"Không ghi được: {e}")
else:
    st.info("Chưa chọn tệp.")
