# =============================================================================
# app.py - Ứng dụng web mẫu bằng Streamlit, chạy trên máy CLIENT (cổng 8501-8510, xem run.sh).
# Đây là trang chính; các file trong thư mục pages/ tự thành các trang con (menu bên trái, địa chỉ /tên_trang).
# Mục đích: minh hoạ một ứng dụng web CÓ THAO TÁC NGƯỜI DÙNG (nhập liệu, chọn, bấm nút, tải file)
# và cách nối ứng dụng với cụm (truy vấn Hive). Sửa file này rồi lưu: Streamlit tự nạp lại,
# chỉ cần bấm "Rerun" hoặc F5 trên trình duyệt.
#
# Cách Streamlit hoạt động (cần nhớ khi giải thích): mỗi lần người dùng thao tác (kéo thanh trượt,
# bấm nút...), Streamlit CHẠY LẠI toàn bộ file này từ trên xuống; giá trị các ô nhập được trả về
# ngay trong biến Python nên không cần viết HTML/JavaScript.
# =============================================================================
import os

import numpy as np
import pandas as pd
import streamlit as st

st.set_page_config(page_title="Cụm Hadoop - ứng dụng mẫu", layout="wide")
st.title("Ứng dụng mẫu trên cụm Hadoop")
st.caption("Streamlit chạy trên máy client. Hai tab bên dưới: thao tác dữ liệu cục bộ và truy vấn Hive. Trang \"Tải lên tệp\" nằm ở menu bên trái.")

tab_demo, tab_hive = st.tabs(["1. Tạo và vẽ dữ liệu", "2. Truy vấn Hive"])

# ---------------------------------------------------------------------------
# Tab 1: thao tác người dùng thuần tuý (không cần cụm)
# ---------------------------------------------------------------------------
with tab_demo:
    # Cột trái: ô nhập; cột phải: kết quả
    left, right = st.columns([1, 2])
    with left:
        name = st.text_input("Tên của bạn", "Bạn")                              # ô nhập chữ
        n = st.slider("Số điểm dữ liệu", min_value=10, max_value=500, value=100)  # thanh trượt
        kind = st.selectbox("Loại dữ liệu", ["sin", "cos", "ngẫu nhiên"])          # hộp chọn
        noise = st.checkbox("Thêm nhiễu", value=False)                            # ô tích
        go = st.button("Tạo dữ liệu")                                             # nút bấm: True ở lần chạy ngay sau khi bấm

    # st.session_state giữ dữ liệu giữa các lần Streamlit chạy lại file (nếu không, bảng sẽ biến mất khi bạn chạm ô khác)
    if go:
        x = np.linspace(0, 4 * np.pi, n)
        y = {"sin": np.sin(x), "cos": np.cos(x), "ngẫu nhiên": np.random.rand(n)}[kind]
        if noise:
            y = y + np.random.normal(0, 0.1, n)
        st.session_state["df"] = pd.DataFrame({"x": x, "y": y})

    with right:
        if "df" in st.session_state:
            df = st.session_state["df"]
            st.success(f"Xin chào {name}! Đã tạo {len(df)} điểm ({kind}).")
            st.line_chart(df, x="x", y="y")                                       # biểu đồ đường
            st.dataframe(df.head(20))                                              # bảng 20 dòng đầu
            st.download_button("Tải CSV", df.to_csv(index=False).encode("utf-8"), "du_lieu.csv", "text/csv")
        else:
            st.info("Chọn tham số ở bên trái rồi bấm 'Tạo dữ liệu'.")

# ---------------------------------------------------------------------------
# Tab 2: nối với cụm - gửi câu SQL tới HiveServer2 và hiện kết quả
# ---------------------------------------------------------------------------
with tab_hive:
    c1, c2, c3 = st.columns(3)
    # HIVE_HOST do setup-client.sh lưu trong /etc/hadoop-cluster.env (shell đăng nhập nạp vào môi trường); không có thì dùng "hiveserver2".
    host = c1.text_input("HiveServer2", os.environ.get("HIVE_HOST", "hiveserver2"))
    port = c2.number_input("Cổng", value=10000, step=1)
    user = c3.text_input("Người dùng", "hadoop")
    sql = st.text_area("Câu SQL (một câu, không có dấu chấm phẩy ở cuối)", "show databases", height=100)

    if st.button("Chạy truy vấn"):
        try:
            from pyhive import hive          # driver nối HiveServer2 (setup-client.sh đã cài vào .venv)
            with st.spinner("Đang chạy trên Hive (lần đầu có thể mất vài chục giây)..."):
                conn = hive.Connection(host=host, port=int(port), username=user, auth="NONE")
                df = pd.read_sql(sql.strip().rstrip(";"), conn)   # pandas đọc kết quả truy vấn thành bảng
                conn.close()
            st.success(f"Xong: {len(df)} dòng.")
            st.dataframe(df)
        except Exception as e:                # hiện lỗi thân thiện thay vì làm sập trang
            st.error(f"Không chạy được: {e}")
            st.caption("Kiểm tra HiveServer2 đã chạy chưa (start-hiveserver2.sh status trên máy hiveserver2).")
