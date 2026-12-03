#!/usr/bin/env python3
"""
vn_nhan_khau.py - Sinh HỌ TÊN và SỐ ĐIỆN THOẠI người Việt theo đúng quy luật thực tế (không dùng Faker).

Quy luật về HỌ TÊN được mô phỏng
  1. Cấu trúc: Họ + Tên đệm (0-2 âm tiết) + Tên chính. Phổ biến nhất là 3 chữ. Tên 4 chữ tăng dần ở
     thế hệ trẻ (ghép họ mẹ: "Nguyễn Trần Minh Khôi", hoặc tên chính 2 âm tiết: "Lê Ngọc Khánh Linh").
  2. Họ: rất tập trung. Nguyễn ~31-38%, Trần ~11%, Lê ~9%, Phạm ~6-7%, top 15 họ chiếm ~90% dân số.
     Một số họ có biến thể theo vùng: Hoàng (Bắc) ~ Huỳnh (Trung/Nam), Vũ (Bắc) ~ Võ (Trung/Nam);
     Trịnh, Đặng, Bùi, Đỗ thiên về miền Bắc; Lâm, Châu, Trương, Quách, Thạch thiên về miền Nam.
  3. Tên đệm theo giới và thế hệ: "Văn" (nam) và "Thị" (nữ) gần như mặc định ở thế hệ trước 1960,
     giảm mạnh ở thế hệ sinh sau 2000 (thay bằng Minh, Gia, Bảo, Ngọc, Khánh...).
     Phụ nữ thế hệ 1960-1999 rất hay có dạng "Thị + đệm phụ + tên": Nguyễn Thị Thu Hương.
  4. Tên chính theo thế hệ: người sinh trước 1960 hay có tên Hùng, Thắng, Lợi, Lan, Hoa, Cúc...;
     thế hệ 1980-1999 hay có Tuấn, Hùng, Dũng, Hương, Trang, Linh...; trẻ sinh sau 2013 hay có
     Bảo, Khôi, An, Gia Bảo, Minh Anh, Bảo Ngọc...
     Độ phổ biến trong mỗi danh sách giảm dần theo phân phối Zipf (tên đầu danh sách gặp nhiều hơn).
  5. Không lặp âm tiết (không có "Minh Minh"); họ mẹ khác họ cha.
  6. Một tỉ lệ nhỏ tên dân tộc thiểu số có quy luật riêng: H'Mông (Giàng A Páo, Sùng Thị Mỷ) ở miền Bắc,
     Khmer (Thạch, Danh, Sơn...) ở miền Nam - danh sách rút gọn, mang tính minh họa.

Quy luật về SỐ ĐIỆN THOẠI được mô phỏng
  - Di động: 10 chữ số = 0 + mã mạng 2 số + 7 số thuê bao (từ 09/2018 thuê bao 11 số được chuyển sang 10 số:
    016x->03x Viettel, 012x->07x/08x MobiFone/VinaPhone, 018x->05x Vietnamobile, 0199->059 Gmobile).
  - Thị phần (ước lượng): Viettel ~ một nửa, VinaPhone ~ một phần tư, MobiFone ~ một phần năm, phần còn lại
    là Vietnamobile, Gmobile, Itel (087), Wintel (055).
  - Đầu số theo tuổi: người lớn tuổi hay giữ số 09x cấp sớm; đầu số chuyển đổi từ 11 số (03x, 07x, 081-085)
    và đầu số mới (086, 088, 089, 087, 052, 055) phổ biến hơn ở người trẻ.
  - Cố định: 02 + mã vùng + số thuê bao, tổng 11 chữ số (024 Hà Nội, 028 TP.HCM, 0236 Đà Nẵng...),
    chỉ một tỉ lệ nhỏ, chủ yếu người cao tuổi.
  - Mỗi người một số khác nhau (hoán vị affine trên 10^7), trừ trường hợp CÓ CHỦ ĐÍCH dùng chung
    (trẻ em khai số của người giám hộ - xử lý ở chương trình gọi).
  - Định dạng ghi sai (cho bài kiểm tra chất lượng): "+84 912 345 678", "84912345678", "0912.345.678",
    "0912 345 678", hoặc số 11 chữ số cũ chưa chuyển đổi "01689123456".

Dùng:
    rng = np.random.default_rng(1)
    vung = sinh_vung(rng)                              # "Bắc" / "Trung" / "Nam"
    ten  = sinh_ho_ten(rng, "Nữ", 1985, vung)         # "Nguyễn Thị Thu Hương"
    sdt  = sinh_sdt(rng, idx=123, tuoi=40, vung=vung)  # "0983xxxxxx"
    python vn_nhan_khau.py                             # in mẫu và thống kê kiểm tra
"""

from __future__ import annotations

import unicodedata

import numpy as np

# =============================================================================
# 1. VÙNG MIỀN (tỉ lệ dân số xấp xỉ)
# =============================================================================
VUNG = (["Bắc", "Trung", "Nam"], [0.38, 0.24, 0.38])   # Trung gồm Bắc Trung Bộ, Duyên hải, Tây Nguyên


def sinh_vung(rng) -> str:
    return VUNG[0][int(rng.choice(3, p=VUNG[1]))]


# =============================================================================
# 2. HỌ
# =============================================================================
# (họ, tỉ lệ %, hệ số Bắc, hệ số Trung, hệ số Nam). Hoàng/Huỳnh, Vũ/Võ xử lý riêng theo vùng.
_HO = [
    ("Nguyễn", 34.0, 1, 1, 1), ("Trần", 11.0, 1, 1, 1), ("Lê", 9.0, 1, 1.1, 1), ("Phạm", 6.5, 1.2, 1, 0.9),
    ("@HoangHuynh", 5.0, 1, 1, 1), ("Phan", 4.5, 0.7, 1.4, 1.1), ("@VuVo", 3.9, 1, 1, 1),
    ("Đặng", 2.1, 1.3, 1, 0.8), ("Bùi", 2.0, 1.4, 0.9, 0.7), ("Đỗ", 1.4, 1.4, 0.8, 0.8),
    ("Hồ", 1.4, 0.6, 1.8, 1), ("Ngô", 1.3, 1.1, 1, 0.9), ("Dương", 1.2, 1, 1, 1), ("Đinh", 1.0, 1.3, 1, 0.7),
    ("Trịnh", 0.8, 1.9, 0.6, 0.3), ("Đào", 0.7, 1.6, 0.7, 0.6), ("Mai", 0.6, 1, 1, 1), ("Trương", 0.6, 0.6, 1, 1.4),
    ("Lý", 0.5, 0.8, 0.8, 1.4), ("Cao", 0.5, 1, 1.1, 1), ("Lương", 0.5, 1.2, 1, 0.8), ("Hà", 0.5, 1.5, 0.8, 0.6),
    ("Tạ", 0.4, 1.5, 0.7, 0.6), ("Lâm", 0.4, 0.4, 0.7, 1.8), ("Châu", 0.3, 0.3, 0.8, 1.9),
    ("Chu", 0.3, 1.8, 0.6, 0.4), ("Lưu", 0.3, 0.9, 0.8, 1.3), ("Kiều", 0.2, 1.6, 0.7, 0.6),
    ("Phùng", 0.2, 1.7, 0.6, 0.5), ("Vương", 0.2, 1, 0.9, 1.1), ("Triệu", 0.2, 1.4, 0.8, 0.8),
    ("Thái", 0.2, 0.8, 1.4, 1), ("Tô", 0.2, 1.1, 0.9, 1), ("Quách", 0.15, 0.6, 0.7, 1.6),
    ("Tăng", 0.15, 0.4, 0.8, 1.8), ("Nghiêm", 0.1, 1.8, 0.6, 0.4), ("Doãn", 0.1, 1.8, 0.7, 0.4),
    ("Lại", 0.1, 1.6, 0.7, 0.6), ("Khúc", 0.08, 2, 0.5, 0.3), ("Hứa", 0.1, 0.7, 0.8, 1.5),
    ("Mạc", 0.07, 1.6, 0.7, 0.6), ("Thân", 0.07, 1.8, 0.6, 0.4), ("Văn", 0.1, 1, 1, 1),
    ("Tôn", 0.08, 0.6, 1.2, 1.3), ("Giang", 0.08, 1, 1, 1), ("Lục", 0.05, 1.8, 0.6, 0.4),
]
_HOANG = {"Bắc": 0.95, "Trung": 0.45, "Nam": 0.12}    # xác suất "Hoàng" (ngược lại là "Huỳnh")
_VU = {"Bắc": 0.92, "Trung": 0.30, "Nam": 0.12}        # xác suất "Vũ" (ngược lại là "Võ")


def _ho_table(vung):
    k = {"Bắc": 2, "Trung": 3, "Nam": 4}[vung]
    names = [h[0] for h in _HO]
    w = np.array([h[1] * h[k] for h in _HO])
    return names, w / w.sum()


_HO_T = {v: _ho_table(v) for v in VUNG[0]}


def sinh_ho(rng, vung="Bắc") -> str:
    names, p = _HO_T[vung]
    h = names[int(rng.choice(len(names), p=p))]
    if h == "@HoangHuynh":
        return "Hoàng" if rng.random() < _HOANG[vung] else "Huỳnh"
    if h == "@VuVo":
        return "Vũ" if rng.random() < _VU[vung] else "Võ"
    return h


# =============================================================================
# 3. TÊN ĐỆM & TÊN CHÍNH THEO THẾ HỆ
# =============================================================================
def the_he(nam_sinh: int) -> int:
    """0: <1960, 1: 1960-1979, 2: 1980-1999, 3: 2000-2012, 4: >=2013"""
    return 0 if nam_sinh < 1960 else 1 if nam_sinh < 1980 else 2 if nam_sinh < 2000 else 3 if nam_sinh < 2013 else 4


# Tỉ lệ đệm mặc định "Văn"/"Thị" theo thế hệ
P_VAN = [0.62, 0.45, 0.25, 0.10, 0.04]
P_THI = [0.88, 0.72, 0.45, 0.15, 0.04]

DEM_NAM = [
    "Đình Hữu Xuân Công Ngọc Quang Đức Bá Minh Thanh Duy Trọng Khắc Như Viết Tiến Mạnh",      # <1960
    "Đức Minh Quang Hữu Thanh Ngọc Đình Xuân Công Mạnh Anh Hoàng Tuấn Trung Duy Hồng Quốc",   # 1960-79
    "Minh Đức Quang Anh Hoàng Tuấn Thanh Ngọc Hữu Duy Trung Hải Quốc Thành Mạnh Việt Tiến",   # 1980-99
    "Minh Đức Gia Hoàng Quang Anh Tuấn Bảo Nhật Hải Đăng Thành Trung Quốc Duy Khánh Việt",    # 2000-12
    "Minh Gia Bảo Đức Hoàng Nhật Đăng Anh Quang Khánh Thiện An Hải Tuệ Phúc Trí Duy",         # >=2013
]
DEM_NU = [
    "Ngọc Kim Thanh Hồng Xuân Bích Minh Phương Thu Mai",
    "Thu Thanh Ngọc Hồng Kim Minh Thúy Phương Bích Lan Mai Thùy Hoài",
    "Thu Ngọc Thanh Thùy Phương Minh Hồng Kim Mai Diệu Thúy Hà Lan Hoài Quỳnh",
    "Ngọc Thu Khánh Phương Minh Thùy Bảo Hà Mai Diệu Quỳnh Thanh Hải Linh Yến",
    "Ngọc Bảo Khánh Minh Gia Phương Tuệ An Diệp Hà Mai Thảo Quỳnh Thanh Hải",
]
# Đệm phụ sau "Thị" (Nguyễn Thị THU Hương)
DEM_PHU_THI = "Thu Thanh Ngọc Kim Hồng Minh Thúy Mai Phương Bích Thùy Hải Hoài Lan Thảo Bảo".split()

TEN_NAM = [
    "Hùng Thắng Lợi Chiến Bình Hòa Thành Sơn Hải Phúc Lộc Tâm Nghĩa Cường Dũng Minh Quang Tiến Toàn "
    "Thịnh Vinh Hiển Khang Trung Đạt Thuận Kiên Định Phương Tài",
    "Hùng Dũng Tuấn Hải Thắng Cường Sơn Long Thành Minh Quang Trung Bình Hòa Hưng Nam Phong Đức Toàn "
    "Tiến Việt Hoàng Hiếu Hiệp Lâm Khánh Vinh Tùng Thanh Chính",
    "Tuấn Hùng Dũng Hải Cường Long Nam Minh Hiếu Tùng Đức Huy Hoàng Trung Quang Sơn Thành Việt Thắng "
    "Hưng Phong Linh Khánh Tú Hiệp Anh Duy Lâm Đạt Bình",
    "Huy Minh Đức Hoàng Khánh Duy Đạt Long Nam Phong Quân Sơn Tùng Việt Hiếu Thành Tuấn Hải Trung "
    "Anh Hưng Kiên Vũ Khoa Lâm Phúc Thắng Tâm Nhật Quang",
    "Bảo Khôi Minh An Nam Phúc Khang Huy Lâm Đăng Quân Duy Kiên Long Khoa Phong Hưng Vinh Nhân "
    "Thịnh Tín Trí Hải Tùng Hiếu Quang Sơn Việt Hoàng Đức",
]
TEN_NU = [
    "Lan Hoa Hồng Huệ Cúc Mai Đào Liên Thủy Nga Hằng Tuyết Xuân Thu Hiền Nhung Lý Hương Bình "
    "Tâm Hạnh Loan Oanh Yến Vân Sen Thơm Hải",
    "Hương Hằng Hà Lan Nga Hạnh Hiền Dung Thủy Hoa Loan Oanh Yến Thu Mai Hồng Huyền Phượng Liên "
    "Tuyết Vân Thúy Nhung Hảo Lý Bình Tâm Xuân Thanh Minh",
    "Hương Trang Linh Hằng Hà Huyền Thảo Ngọc Phương Nga Hạnh Hiền Thủy Lan Mai Dung Nhung Thúy "
    "Yến Vân Hoa Loan Oanh Anh Giang Ly Châu Hồng Quyên Hải",
    "Linh Trang Ngọc Anh Huyền Thảo Hương Nhung Vy Uyên Nhi Mai Hà My Phương Quỳnh Giang Ly "
    "Yến Hân Trâm Thư Châu Hằng Diệp Thùy Ngân Hiền Lan Vân",
    "Anh Linh Ngọc Vy An Chi Châu Nhi Hân Thư Diệp Khuê My Trâm Như Nhiên Ngân Hà Mai Thảo "
    "Uyên Quyên Phương Trang Giang Yến Tú Lam Đan Hằng",
]
# Tên chính 2 âm tiết (thế hệ trẻ)
TEN_GHEP_NAM = ("Gia Bảo Minh Khôi Minh Khang Đức Minh Anh Khoa Minh Quân Hải Đăng Gia Huy Bảo Long "
                "Hoàng Nam Minh Đức Đăng Khoa Phúc An Thiên Ân Bảo Nam Gia Khánh").split()
TEN_GHEP_NU = ("Minh Anh Bảo Anh Gia Hân Khánh Linh Bảo Ngọc Tuệ An Ngọc Diệp Minh Châu Khánh An Phương Linh "
               "Bảo Châu Thảo Nguyên Quỳnh Anh Hà My Mai Anh Hoài An").split()
TEN_GHEP_NAM = [" ".join(TEN_GHEP_NAM[i:i + 2]) for i in range(0, len(TEN_GHEP_NAM), 2)]
TEN_GHEP_NU = [" ".join(TEN_GHEP_NU[i:i + 2]) for i in range(0, len(TEN_GHEP_NU), 2)]

DEM_NAM = [s.split() for s in DEM_NAM]
DEM_NU = [s.split() for s in DEM_NU]
TEN_NAM = [s.split() for s in TEN_NAM]
TEN_NU = [s.split() for s in TEN_NU]

# Tỉ lệ cấu trúc theo thế hệ: (2 chữ, 4 chữ - phần còn lại là 3 chữ)
P_2CHU = [0.04, 0.02, 0.015, 0.01, 0.01]
P_4CHU = [0.02, 0.04, 0.08, 0.16, 0.26]
P_TEN_GHEP = [0.0, 0.0, 0.01, 0.10, 0.22]   # tên chính 2 âm tiết
P_HO_ME = [0.0, 0.01, 0.05, 0.25, 0.40]      # trong số tên 4 chữ: dạng ghép họ mẹ


def _zipf(rng, lst, s=0.85):
    w = 1.0 / np.arange(1, len(lst) + 1) ** s
    return lst[int(rng.choice(len(lst), p=w / w.sum()))]


def _ten_dan_toc(rng, gioi, vung):
    if vung == "Bắc":                         # H'Mông
        ho = _zipf(rng, ["Giàng", "Sùng", "Thào", "Vàng", "Lý", "Mùa", "Hờ", "Lầu", "Má", "Tráng"])
        if gioi == "Nam":
            return f"{ho} {_zipf(rng, ['A', 'Seo', 'A', 'Mí'])} " + \
                   _zipf(rng, ["Páo", "Chư", "Dế", "Sính", "Pó", "Lử", "Chứ", "Dình", "Tủa", "Vừ", "Sử", "Giàng"])
        return f"{ho} Thị " + _zipf(rng, ["Mỷ", "Dở", "Chở", "Sua", "Mai", "Pà", "Dợ", "Súa", "Say", "Sùng"])
    ho = _zipf(rng, ["Thạch", "Danh", "Sơn", "Kim", "Lâm", "Châu", "Lý", "Trần"])  # Khmer Nam Bộ
    if gioi == "Nam":
        return f"{ho} " + _zipf(rng, ["Sóc", "Sang", "Sa Rinh", "Phol", "Sô Phal", "Chanh", "Mon", "Ri", "Sà Ron"])
    return f"{ho} Thị " + _zipf(rng, ["Sa Ri", "Sóc", "Sa Phia", "Chanh Thy", "Mol", "Ni", "Sà Rương"])


def sinh_ho_ten(rng, gioi: str, nam_sinh: int, vung: str = "Bắc", p_dan_toc: float = 0.015) -> str:
    """Sinh họ tên đầy đủ. gioi: 'Nam' / 'Nữ'; vung: 'Bắc' / 'Trung' / 'Nam'."""
    if vung != "Trung" and rng.random() < p_dan_toc:
        return _ten_dan_toc(rng, gioi, vung)
    g = the_he(nam_sinh)
    nam = gioi == "Nam"
    ho = sinh_ho(rng, vung)

    if rng.random() < P_TEN_GHEP[g]:
        ten = _zipf(rng, TEN_GHEP_NAM if nam else TEN_GHEP_NU, 0.6)
    else:
        ten = _zipf(rng, TEN_NAM[g] if nam else TEN_NU[g])
    ten_set = set(ten.split())

    u = rng.random()
    if u < P_2CHU[g] and " " not in ten:
        return f"{ho} {ten}"

    def dem_thuong():
        pool = [d for d in (DEM_NAM[g] if nam else DEM_NU[g]) if d not in ten_set]
        return _zipf(rng, pool, 0.7)

    # đệm chính
    if nam:
        dem = ["Văn"] if rng.random() < P_VAN[g] else [dem_thuong()]
    else:
        dem = ["Thị"] if rng.random() < P_THI[g] else [dem_thuong()]

    # tên chính 2 âm tiết đã đủ 4 chữ khi có đệm; tránh "Văn/Thị" trước tên ghép hiện đại
    if " " in ten:
        if dem[0] in ("Văn", "Thị"):
            dem = [dem_thuong()]
        if rng.random() < 0.35:              # Nguyễn Gia Bảo (không đệm) cũng rất phổ biến
            dem = []
    elif rng.random() < P_4CHU[g] / max(1e-9, 1 - P_2CHU[g]):
        if rng.random() < P_HO_ME[g]:        # ghép họ mẹ: Nguyễn Trần Minh Khôi
            ho_me = ho
            while ho_me == ho:
                ho_me = sinh_ho(rng, vung)
            d2 = dem_thuong() if dem[0] in ("Văn", "Thị") else dem[0]
            dem = [ho_me, d2]
        elif dem[0] == "Thị":                # Nguyễn Thị Thu Hương
            dem.append(_zipf(rng, [d for d in DEM_PHU_THI if d not in ten_set], 0.6))
        elif g >= 2:                          # Nguyễn Hoàng | Gia Bảo: đệm + tên chính 2 âm tiết
            ten = _zipf(rng, TEN_GHEP_NAM if nam else TEN_GHEP_NU, 0.6)
            ten_set = set(ten.split())
            dem = [d for d in [dem_thuong()] if d not in ten_set and dem[0] not in ("Văn", "Thị")] or \
                  [d for d in [dem_thuong()] if d not in ten_set][:1]
    elif not nam and dem[0] == "Thị" and g in (1, 2) and rng.random() < 0.30:
        dem.append(_zipf(rng, [d for d in DEM_PHU_THI if d not in ten_set], 0.6))

    return unicodedata.normalize("NFC", " ".join([ho, *dem, ten]))


# =============================================================================
# 4. SỐ ĐIỆN THOẠI
# =============================================================================
# nhà mạng: (thị phần ước lượng, {nhóm đầu số: [đầu số]})
#   goc   = 09x cấp sớm;  chuyen = chuyển từ 11 số năm 2018;  moi = đầu số cấp sau
NHA_MANG = {
    "Viettel":      (0.530, {"goc": ["096", "097", "098"], "chuyen": [f"03{i}" for i in range(2, 10)], "moi": ["086"]}),
    "VinaPhone":    (0.240, {"goc": ["091", "094"], "chuyen": ["081", "082", "083", "084", "085"], "moi": ["088"]}),
    "MobiFone":     (0.185, {"goc": ["090", "093"], "chuyen": ["070", "076", "077", "078", "079"], "moi": ["089"]}),
    "Vietnamobile": (0.030, {"goc": ["092"], "chuyen": ["056", "058"], "moi": ["052"]}),
    "Gmobile":      (0.006, {"goc": ["099"], "chuyen": ["059"]}),
    "Itel":         (0.007, {"moi": ["087"]}),
    "Wintel":       (0.002, {"moi": ["055"]}),
}
_MANG = list(NHA_MANG)
_MANG_P = np.array([NHA_MANG[m][0] for m in _MANG]); _MANG_P /= _MANG_P.sum()

# trọng số từng đầu số = quy mô cơ sở của nhóm x hệ số theo tuổi người dùng
_CO_SO = {"goc": 1.0, "chuyen": 0.7, "moi": 0.45}
_HE_SO_TUOI = [(50, {"goc": 1.6, "chuyen": 0.8, "moi": 0.35}),
               (30, {"goc": 1.0, "chuyen": 1.0, "moi": 0.8}),
               (0,  {"goc": 0.6, "chuyen": 1.1, "moi": 1.3})]

# Đổi ngược 10 số -> 11 số cũ (để sinh dữ liệu "chưa chuyển đổi")
DAU_SO_CU = {"032": "0162", "033": "0163", "034": "0164", "035": "0165", "036": "0166", "037": "0167",
             "038": "0168", "039": "0169", "070": "0120", "079": "0121", "077": "0122", "076": "0126",
             "078": "0128", "083": "0123", "084": "0124", "085": "0125", "081": "0127", "082": "0129",
             "056": "0186", "058": "0188", "059": "0199"}

# Mã vùng điện thoại cố định (rút gọn) theo miền
MA_VUNG = {"Bắc": ["024"] * 6 + ["0225", "0222", "0220", "0221", "0226", "0228", "0237", "0238"],
           "Trung": ["0236"] * 3 + ["0234", "0235", "0256", "0258", "0262", "0269", "0232", "0233"],
           "Nam": ["028"] * 6 + ["0292", "0251", "0274", "0272", "0273", "0270", "0254", "0277"]}

_M = 10_000_000
_KHOA = (0x9E3779B1, 0x85EBCA77, 0xC2B2AE3D, 0x27D4EB2F)


def _feistel24(x: int) -> int:
    L, R = x >> 12, x & 0xFFF
    for k in _KHOA:
        L, R = R, L ^ ((((R * k) >> 7) ^ (R * 0x2545F491)) & 0xFFF)
    return (L << 12) | R


def _thue_bao(idx: int) -> str:
    """Hoán vị giả ngẫu nhiên 1-1 trên [0, 10^7): idx khác nhau -> số thuê bao khác nhau, không lộ quy luật."""
    x = (idx + 4_271_903) % _M     # lệch để idx = 0 không cho "0000000"
    while True:                     # cycle-walking: Feistel là song ánh trên 2^24, lặp tới khi rơi vào [0, 10^7)
        x = _feistel24(x)
        if x < _M:
            return f"{x:07d}"


def sinh_sdt(rng, idx: int, tuoi: int, vung: str = "Bắc", p_co_dinh: float = 0.0) -> str:
    """Sinh số điện thoại DUY NHẤT theo idx (0 <= idx < 10^7). tuoi: tuổi người dùng số."""
    if p_co_dinh and rng.random() < p_co_dinh:
        mv = _zipf(rng, MA_VUNG[vung], 0.3)
        # tổng 11 chữ số: mã vùng 3 số (024/028) + 8 số; mã vùng 4 số + 7 số
        tb = f"{rng.integers(2, 10)}{_thue_bao(idx)}" if len(mv) == 3 else _thue_bao(idx)
        return mv + tb
    mang = _MANG[int(rng.choice(len(_MANG), p=_MANG_P))]
    hs = next(w for t, w in _HE_SO_TUOI if tuoi >= t)
    dau_so, w = [], []
    for k, ds in NHA_MANG[mang][1].items():
        dau_so += ds
        w += [_CO_SO[k] * hs[k]] * len(ds)
    w = np.array(w)
    dau = dau_so[int(rng.choice(len(dau_so), p=w / w.sum()))]
    return dau + _thue_bao(idx)


def lam_ban_sdt(rng, sdt: str) -> tuple[str, str]:
    """Ghi số điện thoại theo một định dạng KHÔNG chuẩn. Trả về (chuỗi lỗi, mô tả)."""
    if not sdt.startswith("0") or len(sdt) != 10:          # số cố định: chỉ thêm dấu cách
        return f"{sdt[:-8]} {sdt[-8:-4]} {sdt[-4:]}", "cách khoảng"
    kieu = int(rng.integers(0, 5))
    if kieu == 0:
        return f"+84 {sdt[1:4]} {sdt[4:7]} {sdt[7:]}", "+84 có khoảng trắng"
    if kieu == 1:
        return "84" + sdt[1:], "84 không có số 0"
    if kieu == 2:
        return f"{sdt[:4]}.{sdt[4:7]}.{sdt[7:]}", "dấu chấm"
    if kieu == 3:
        return f"{sdt[:4]} {sdt[4:7]} {sdt[7:]}", "khoảng trắng"
    cu = DAU_SO_CU.get(sdt[:3])
    if cu:
        return cu + sdt[3:], "số 11 chữ số chưa chuyển đổi"
    return f"{sdt[:4]}-{sdt[4:7]}-{sdt[7:]}", "gạch ngang"


def chuan_hoa_sdt(s: str) -> str | None:
    """Hàm chuẩn hóa mẫu (có thể chuyển thành UDF): trả về số 10/11 chữ số chuẩn hoặc None."""
    import re
    d = re.sub(r"\D", "", s or "")
    if d.startswith("84") and len(d) in (11, 12):
        d = "0" + d[2:]
    if len(d) == 11 and d[:4] in {v: k for k, v in DAU_SO_CU.items()}:
        d = {v: k for k, v in DAU_SO_CU.items()}[d[:4]] + d[4:]
    if len(d) == 10 and d[0] == "0" and d[1] in "35789":
        return d
    if len(d) == 11 and d.startswith("02"):
        return d
    return None


# =============================================================================
# 5. KIỂM TRA NHANH
# =============================================================================
if __name__ == "__main__":
    from collections import Counter
    rng = np.random.default_rng(2026)
    print("== Mẫu họ tên theo thế hệ ==")
    for ns in (1945, 1970, 1990, 2005, 2018):
        for gioi in ("Nam", "Nữ"):
            v = sinh_vung(rng)
            print(f"  {ns} {gioi:3s} {v:5s}:", " | ".join(sinh_ho_ten(rng, gioi, ns, v) for _ in range(5)))
    N = 100_000
    data = [(sinh_vung(rng), int(rng.integers(1930, 2025)), "Nam" if rng.random() < .5 else "Nữ") for _ in range(N)]
    names = [sinh_ho_ten(rng, g, ns, v) for v, ns, g in data]
    ho = Counter(n.split()[0] for n in names)
    print("\n== Top họ (%) ==", {k: round(c / N * 100, 1) for k, c in ho.most_common(10)})
    print("== Số chữ trong tên (%) ==", {k: round(c / N * 100, 1) for k, c in sorted(Counter(len(n.split()) for n in names).items())})
    thi = [("Thị" in n.split()[1:-1]) for n, (_, ns, g) in zip(names, data) if g == "Nữ"]
    gens = [the_he(ns) for _, ns, g in data if g == "Nữ"]
    print("== Nữ có đệm 'Thị' theo thế hệ (%) ==",
          {g: round(np.mean([t for t, gg in zip(thi, gens) if gg == g]) * 100) for g in range(5)})
    for v in VUNG[0]:
        sub = [n.split()[0] for n, (vv, _, _) in zip(names, data) if vv == v]
        c = Counter(sub)
        print(f"   {v}: Hoàng {c['Hoàng']} / Huỳnh {c['Huỳnh']}   Vũ {c['Vũ']} / Võ {c['Võ']}")
    sdt = [sinh_sdt(rng, i, int(rng.integers(18, 85)), "Bắc", 0.03) for i in range(N)]
    print("\n== Số điện thoại mẫu ==", sdt[:8])
    print("   duy nhất:", len(set(sdt)) == N, "| top đầu số:", Counter(s[:3] for s in sdt).most_common(8))
    for s in sdt[:6]:
        b, mt = lam_ban_sdt(rng, s)
        print(f"   {s} -> {b!r:20s} ({mt}) -> chuẩn hóa lại: {chuan_hoa_sdt(b)}")