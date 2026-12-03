#!/usr/bin/env python3
"""
gen_medical_data.py - Sinh dữ liệu y tế TỔNG HỢP (synthetic) bằng NumPy, chạy song song.
Họ tên, số điện thoại, vùng miền sinh bằng module vn_nhan_khau.py (đặt cùng thư mục) theo quy luật thực tế;
Faker (tùy chọn) chỉ còn dùng để sinh địa chỉ.

Mặc định (bằng quy mô tối thiểu đề bài yêu cầu): 50.000 bệnh nhân, 501.000 lượt khám yêu cầu (thực sinh trên 500.000), 3.000 bác sĩ, 130 bệnh (ICD-10), 22 khoa,
giai đoạn 2020-01-01 .. 2025-12-31.

Đầu ra mặc định: <thư mục dự án>/medical_data/benh_vien_demo (đổi bằng --out).
Mỗi bảng là MỘT THƯ MỤC chứa nhiều file part-<timestamp>_TTPPP.csv[.gz], có header:
  TT = thứ tự thread/shard, PPP = thứ tự phần (mỗi file <= --max-file-mb, mặc định 200 MB, lớn hơn thì cắt thành nhiều phần),
  <timestamp> = nhãn thời điểm GIẢ LẬP (yyyymmddHHMMSS, mặc định = 00:00:00 ngày sau --end, luôn sau ca nhập viện cuối cùng) đặt TRƯỚC chỉ số phần, nên sắp xếp theo tên thì các lượt sinh dữ liệu nằm riêng từng nhóm,
  lần sinh sau bổ sung được mà không ghi đè phần cũ.
Trong lúc sinh, file có tên tạm .part-TTPPP_threadTT.csv[.gz].tmp (nhãn thread tránh ghi đè); khi mọi thread xong mới đổi thành tên chính thức.
Cấu trúc đúng để đưa lên HDFS (/data/medical/raw/<tên CSDL>/<tên bảng>) và tạo EXTERNAL TABLE Hive (OpenCSVSerde + "skip.header.line.count"="1"; giá trị rỗng = NULL,
khi nạp sang ORC dùng NULLIF(TRIM(cot), '') - xem README.md sinh kèm):
    <out>/bac_si/          bác sĩ
    <out>/benh_nhan/       bệnh nhân (kèm bệnh nền, mã thẻ BHYT - rỗng nếu không có thẻ)
    <out>/nhap_vien/       lượt khám (Ngoại trú/Nội trú/Cấp cứu) + CHI PHÍ: tiền khám, giường, phẫu thuật/
                           thủ thuật, xét nghiệm, thuốc, tổng chi phí, tỉ lệ & số tiền BHYT chi trả, người bệnh trả
    <out>/chan_doan_icd/   chẩn đoán ICD-10 (bệnh chính + kèm theo, tính chất Mạn/Cấp tính)
    <out>/don_thuoc/       đơn thuốc (đơn giá, thành tiền)
    <out>/xet_nghiem/      xét nghiệm (ngưỡng tham chiếu, cờ H/L, đơn giá)
    <out>/thanh_toan/      hóa đơn thanh toán ra viện (1-1 với lượt khám): tạm ứng, BHYT, miễn giảm,
                           thu thêm/hoàn trả, hình thức thanh toán, công nợ
    <out>/_loi_da_cai/     "đáp án" các lỗi dữ liệu đã cài (để đối chiếu kết quả kiểm tra chất lượng)
    <out>/README.md        mô tả bộ dữ liệu, sinh tự động sau mỗi lần chạy: các bảng, số dòng, quan hệ (sơ đồ
                           Mermaid), từ điển cột kèm ví dụ, danh mục giá trị, bảng giá, danh mục ICD-10, lỗi cài
                           sẵn, cách đọc bằng pandas/Spark, DDL Hive staging + ORC phân vùng, ràng buộc kiểm tra

Thiết kế để phục vụ các bài demo:
  - Mã ICD ghi KHÔNG CHUẨN (~30%): 'I219', 'i21.9', ' I21.9 ', 'I21,9'... -> UDF phải chuẩn hóa rồi mới
    ánh xạ sang nhóm bệnh. Ngày tháng thật 2020-2025 -> 72 phân vùng năm/tháng.
  - Tái nhập viện trong 30 ngày có chủ đích, xác suất theo bệnh (suy tim, COPD, xơ gan, ung thư... cao hơn).
  - Chi phí lệch phải tự nhiên (phẫu thuật, đặt stent, hóa chất...) + một ít chi phí bất thường cài sẵn.
  - Lỗi chất lượng (điều chỉnh bằng --dirty): null ở nhiều cột, mã ICD rác, chi phí x20-80 / âm,
    thời gian ra < vào, số lượng thuốc <= 0, thành tiền sai, kết quả xét nghiệm phi lý,
    số điện thoại sai định dạng.

Nhân khẩu học:
  - Tuổi bệnh nhân = tháp dân số VN x hệ số sử dụng dịch vụ y tế (trẻ < 5 tuổi và người cao tuổi khám nhiều);
    tỉ lệ nữ thay đổi theo tuổi (cao ở 20-44 do sản khoa và ở người >= 80 tuổi).
  - Họ tên theo thế hệ và vùng miền (xem vn_nhan_khau.py); --vung-bv Bắc|Trung|Nam đặt vị trí bệnh viện.
  - Số điện thoại 10 số đúng đầu số nhà mạng, đầu số phụ thuộc tuổi; trẻ em khai số người giám hộ
    (một phần trùng số với người lớn khác - cùng gia đình); ~2% ghi sai định dạng (+84, dấu chấm, số 11 chữ số cũ).
  - Bác sĩ: tuổi 24 - tuổi nghỉ hưu, học vị khớp với tuổi (CKI >= 28, CKII >= 35, PGS >= 45...),
    tỉ lệ nữ theo khoa (Sản, Nhi cao; Ngoại, Chấn thương thấp), ngày vào làm sau khi tốt nghiệp (~24 tuổi).

Dòng thời gian (để lượng khám ổn định, mùa vụ lặp lại hằng năm):
  - mỗi bệnh nhân được theo dõi 3 năm kể từ ngày đăng ký; ngày đăng ký rải từ gần 3 năm TRƯỚC --start đến sát --end,
    nên ngay đầu kỳ bệnh viện đã có sẵn bệnh nhân và cơ cấu tuổi không bị già dần;
  - lượt khám chỉ nằm trong giai đoạn --start..--end và trong 3 năm theo dõi của bệnh nhân;
    bệnh nhân đăng ký trong kỳ có lượt khám đầu tiên đúng ngày đăng ký;
  - số bệnh nhân (và lượt khám) tăng nhẹ theo --growth mỗi năm (mặc định 0.04; 0 = không tăng).

Quan hệ dữ liệu được mô phỏng có chủ đích:
  - bệnh nền phụ thuộc tuổi và giới; bệnh theo giới (sản khoa, tuyến tiền liệt, ung thư vú/cổ tử cung...)
  - chẩn đoán -> khoa -> bác sĩ của khoa; trẻ < 16 tuổi mắc bệnh nội khoa vào khoa Nhi
  - bệnh nền làm tăng nguy cơ biến cố cấp (THA, ĐTĐ -> nhồi máu cơ tim, đột quỵ...)
  - thuốc và xét nghiệm theo bệnh; giá trị xét nghiệm bất thường đặc trưng theo bệnh
  - tính mùa: sốt xuất huyết (mùa mưa), tay chân miệng, bệnh hô hấp (mùa lạnh), tiêu chảy (mùa hè)
  - bệnh nhân tử vong ở lượt khám cuối cùng

Cài đặt:  pip install numpy            (tùy chọn: pip install faker - để có địa chỉ chi tiết hơn)
Chạy:     python gen_medical_data.py --gzip                      # đầy đủ, nén gzip (khuyến nghị)
          python gen_medical_data.py --patients 5000 --visits 50000 --parts 2 --out thu_nghiem
          python gen_medical_data.py --workers 8                  # số tiến trình song song
          python gen_medical_data.py --dirty 0                    # dữ liệu sạch, không cài lỗi
          python gen_medical_data.py --vung-bv Nam                # bệnh viện ở miền Nam
          python gen_medical_data.py --start 2026-01-01 --end 2026-06-30 --seed 9 --id-offset 1000000   # sinh bổ sung giai đoạn sau, mã không trùng

LƯU Ý: Dữ liệu giả lập phục vụ học tập/kiểm thử. Mã và tên bệnh được đối chiếu với bảng ICD-10 chính thức
(icd10_vi.csv, trích từ Phụ lục ICD-10 của Bộ Y tế); thuốc và ngưỡng xét nghiệm là tập rút gọn.
"""

from __future__ import annotations

import argparse
import csv
import glob
import gzip
import io
import os
import sys
import time
from collections import Counter
from concurrent.futures import ProcessPoolExecutor, as_completed
from datetime import date, datetime, timedelta

import numpy as np

from vn_nhan_khau import VUNG, lam_ban_sdt, sinh_ho_ten, sinh_sdt

# =============================================================================
# 1. XÉT NGHIỆM: tên -> (đơn vị, ngưỡng dưới, ngưỡng trên, số chữ số thập phân)
# =============================================================================
LABS = {
    "Glucose máu lúc đói": ("mmol/L", 3.9, 6.4, 1), "HbA1c": ("%", 4.0, 6.0, 1),
    "Creatinin máu": ("µmol/L", 59, 104, 0), "Ure máu": ("mmol/L", 2.5, 7.5, 1),
    "Acid uric máu": ("µmol/L", 202, 416, 0), "Cholesterol toàn phần": ("mmol/L", 3.9, 5.2, 2),
    "Triglycerid": ("mmol/L", 0.46, 1.88, 2), "LDL-C": ("mmol/L", 1.0, 3.4, 2),
    "AST (GOT)": ("U/L", 5, 40, 0), "ALT (GPT)": ("U/L", 5, 40, 0),
    "Bilirubin toàn phần": ("µmol/L", 3.4, 17.1, 1), "Albumin máu": ("g/L", 35, 50, 0),
    "Amylase máu": ("U/L", 28, 100, 0), "Natri máu": ("mmol/L", 135, 145, 0),
    "Kali máu": ("mmol/L", 3.5, 5.0, 1), "Calci toàn phần": ("mmol/L", 2.1, 2.6, 2),
    "Bạch cầu (WBC)": ("G/L", 4.0, 10.0, 1), "Hemoglobin": ("g/L", 120, 160, 0),
    "Tiểu cầu (PLT)": ("G/L", 150, 400, 0), "Hematocrit": ("%", 36, 46, 1), "MCV": ("fL", 80, 100, 0),
    "Ferritin": ("ng/mL", 30, 300, 0), "INR": ("", 0.8, 1.2, 2), "D-Dimer": ("ng/mL", 0, 500, 0),
    "CRP": ("mg/L", 0.1, 5.0, 1), "Procalcitonin": ("ng/mL", 0, 0.5, 2), "Lactat máu": ("mmol/L", 0.5, 2.2, 1),
    "Troponin T hs": ("ng/L", 1, 14, 1), "NT-proBNP": ("pg/mL", 0, 125, 0),
    "TSH": ("mIU/L", 0.4, 4.0, 2), "FT4": ("pmol/L", 12, 22, 1),
    "Bạch cầu niệu": ("Leu/µL", 0, 10, 0), "Beta-hCG": ("mIU/mL", 0, 5, 0),
    "Tải lượng HBV-DNA": ("IU/mL", 0, 20, 0), "Tải lượng HCV-RNA": ("IU/mL", 0, 15, 0),
    "AFP": ("ng/mL", 0, 7, 1), "CEA": ("ng/mL", 0, 5, 1), "CA 15-3": ("U/mL", 0, 30, 1),
    "Cyfra 21-1": ("ng/mL", 0, 3.3, 1), "PSA toàn phần": ("ng/mL", 0, 4, 2), "SCC": ("ng/mL", 0, 1.5, 1),
}
INPATIENT_BASIC = ["Bạch cầu (WBC)", "Hemoglobin", "Tiểu cầu (PLT)", "Creatinin máu", "Natri máu", "Kali máu"]


# =============================================================================
# 2. THUỐC: tên -> (hàm lượng, đường dùng, liều mỗi lần, số lần/ngày, đơn vị, kê 1 đơn vị/đơn?)
# =============================================================================
def _d(hl, duong, lieu, lan, dv, mot=False):
    return (hl, duong, lieu, lan, dv, mot)


U, TM, TRUYEN, TDD = "Uống", "Tiêm tĩnh mạch", "Truyền tĩnh mạch", "Tiêm dưới da"
DRUGS = {
    # Tim mạch
    "Amlodipin": _d("5 mg", U, "1 viên/lần", 1, "viên"), "Losartan": _d("50 mg", U, "1 viên/lần", 1, "viên"),
    "Valsartan": _d("80 mg", U, "1 viên/lần", 1, "viên"), "Perindopril": _d("5 mg", U, "1 viên/lần", 1, "viên"),
    "Hydroclorothiazid": _d("25 mg", U, "1 viên/lần", 1, "viên"), "Bisoprolol": _d("2,5 mg", U, "1 viên/lần", 1, "viên"),
    "Spironolacton": _d("25 mg", U, "1 viên/lần", 1, "viên"), "Furosemid": _d("40 mg", U, "1 viên/lần", 1, "viên"),
    "Digoxin": _d("0,25 mg", U, "1 viên/lần", 1, "viên"), "Rivaroxaban": _d("20 mg", U, "1 viên/lần", 1, "viên"),
    "Aspirin": _d("81 mg", U, "1 viên/lần", 1, "viên"), "Clopidogrel": _d("75 mg", U, "1 viên/lần", 1, "viên"),
    "Nitroglycerin": _d("2,5 mg", U, "1 viên/lần", 2, "viên"), "Enoxaparin": _d("40 mg/0,4 ml", TDD, "1 bơm/lần", 1, "bơm"),
    "Atorvastatin": _d("20 mg", U, "1 viên/lần", 1, "viên"), "Rosuvastatin": _d("10 mg", U, "1 viên/lần", 1, "viên"),
    "Fenofibrat": _d("160 mg", U, "1 viên/lần", 1, "viên"),
    # Nội tiết - chuyển hóa
    "Metformin": _d("850 mg", U, "1 viên/lần", 2, "viên"), "Gliclazid MR": _d("30 mg", U, "1 viên/lần", 1, "viên"),
    "Insulin glargine": _d("100 UI/ml", TDD, "10 UI/lần", 1, "bút", True),
    "Insulin hỗn hợp 30/70": _d("100 UI/ml", TDD, "12 UI/lần", 2, "bút", True),
    "Levothyroxin": _d("50 mcg", U, "1 viên/lần", 1, "viên"), "Thiamazol": _d("5 mg", U, "1 viên/lần", 2, "viên"),
    "Allopurinol": _d("300 mg", U, "1 viên/lần", 1, "viên"), "Colchicin": _d("1 mg", U, "1 viên/lần", 1, "viên"),
    "Kali clorid": _d("600 mg", U, "1 viên/lần", 2, "viên"), "Glucose 30%": _d("20 ml", TM, "1 ống/lần", 1, "ống"),
    "Orlistat": _d("120 mg", U, "1 viên/lần", 3, "viên"),
    # Hô hấp - dị ứng
    "Salbutamol (bình xịt)": _d("100 mcg/liều", "Hít", "2 nhát/lần", 3, "bình", True),
    "Budesonid + Formoterol": _d("160/4,5 mcg/liều", "Hít", "1 nhát/lần", 2, "bình", True),
    "Acetylcystein": _d("200 mg", U, "1 gói/lần", 3, "gói"), "Cetirizin": _d("10 mg", U, "1 viên/lần", 1, "viên"),
    "Loratadin": _d("10 mg", U, "1 viên/lần", 1, "viên"), "Fexofenadin": _d("180 mg", U, "1 viên/lần", 1, "viên"),
    "Fluticason (xịt mũi)": _d("50 mcg/liều", "Xịt mũi", "2 nhát/lần", 1, "lọ", True),
    "Methylprednisolon": _d("16 mg", U, "1 viên/lần", 1, "viên"), "Dexamethason": _d("4 mg", TM, "1 ống/lần", 2, "ống"),
    # Kháng sinh - kháng virus - lao
    "Amoxicilin": _d("500 mg", U, "1 viên/lần", 3, "viên"),
    "Amoxicilin + Acid clavulanic": _d("875/125 mg", U, "1 viên/lần", 2, "viên"),
    "Cefuroxim": _d("500 mg", U, "1 viên/lần", 2, "viên"), "Azithromycin": _d("500 mg", U, "1 viên/lần", 1, "viên"),
    "Clarithromycin": _d("500 mg", U, "1 viên/lần", 2, "viên"), "Doxycyclin": _d("100 mg", U, "1 viên/lần", 2, "viên"),
    "Ciprofloxacin": _d("500 mg", U, "1 viên/lần", 2, "viên"), "Metronidazol": _d("250 mg", U, "2 viên/lần", 2, "viên"),
    "Spiramycin + Metronidazol": _d("750.000 UI/125 mg", U, "2 viên/lần", 2, "viên"),
    "Ceftriaxon": _d("1 g", TM, "1 lọ/lần", 2, "lọ"), "Meropenem": _d("1 g", TRUYEN, "1 lọ/lần", 3, "lọ"),
    "Oseltamivir": _d("75 mg", U, "1 viên/lần", 2, "viên"), "Acyclovir": _d("400 mg", U, "2 viên/lần", 5, "viên"),
    "Tenofovir (TDF)": _d("300 mg", U, "1 viên/lần", 1, "viên"),
    "Sofosbuvir + Velpatasvir": _d("400/100 mg", U, "1 viên/lần", 1, "viên"),
    "RHZE (4FDC)": _d("150/75/400/275 mg", U, "3 viên/lần", 1, "viên"),
    # Tiêu hóa - gan mật
    "Omeprazol": _d("20 mg", U, "1 viên/lần", 1, "viên"), "Esomeprazol": _d("40 mg", U, "1 viên/lần", 1, "viên"),
    "Pantoprazol (tiêm)": _d("40 mg", TM, "1 lọ/lần", 1, "lọ"), "Domperidon": _d("10 mg", U, "1 viên/lần", 3, "viên"),
    "Lactulose": _d("10 g/15 ml", U, "1 gói/lần", 2, "gói"), "Oresol": _d("4,1 g", U, "1 gói/lần", 3, "gói"),
    "Ursodeoxycholic acid": _d("300 mg", U, "1 viên/lần", 2, "viên"), "Ondansetron": _d("8 mg", U, "1 viên/lần", 2, "viên"),
    # Giảm đau - cơ xương khớp
    "Paracetamol": _d("500 mg", U, "1 viên/lần", 3, "viên"), "Tramadol": _d("50 mg", U, "1 viên/lần", 2, "viên"),
    "Meloxicam": _d("7,5 mg", U, "1 viên/lần", 1, "viên"), "Celecoxib": _d("200 mg", U, "1 viên/lần", 1, "viên"),
    "Diclofenac": _d("50 mg", U, "1 viên/lần", 2, "viên"), "Eperison": _d("50 mg", U, "1 viên/lần", 3, "viên"),
    "Glucosamin": _d("1500 mg", U, "1 gói/lần", 1, "gói"), "Alendronat": _d("70 mg", U, "1 viên/tuần", 1, "viên"),
    "Calci carbonat + Vitamin D3": _d("1250 mg/440 UI", U, "1 viên/lần", 1, "viên"),
    "Methotrexat": _d("2,5 mg", U, "4 viên/tuần", 1, "viên"), "Prednisolon": _d("5 mg", U, "2 viên/lần", 1, "viên"),
    # Thần kinh - tâm thần
    "Valproat natri": _d("500 mg", U, "1 viên/lần", 2, "viên"), "Levetiracetam": _d("500 mg", U, "1 viên/lần", 2, "viên"),
    "Levodopa + Benserazid": _d("200/50 mg", U, "1 viên/lần", 3, "viên"), "Donepezil": _d("5 mg", U, "1 viên/lần", 1, "viên"),
    "Pregabalin": _d("75 mg", U, "1 viên/lần", 2, "viên"), "Betahistin": _d("16 mg", U, "1 viên/lần", 3, "viên"),
    "Flunarizin": _d("5 mg", U, "2 viên/lần", 1, "viên"), "Sertralin": _d("50 mg", U, "1 viên/lần", 1, "viên"),
    "Escitalopram": _d("10 mg", U, "1 viên/lần", 1, "viên"), "Olanzapin": _d("10 mg", U, "1 viên/lần", 1, "viên"),
    "Risperidon": _d("2 mg", U, "1 viên/lần", 2, "viên"), "Zolpidem": _d("10 mg", U, "1 viên/lần", 1, "viên"),
    "Diazepam": _d("5 mg", U, "1 viên/lần", 1, "viên"), "Thiamin (Vitamin B1)": _d("100 mg", U, "1 viên/lần", 2, "viên"),
    # Tiết niệu - sản phụ khoa
    "Tamsulosin": _d("0,4 mg", U, "1 viên/lần", 1, "viên"), "Dutasterid": _d("0,5 mg", U, "1 viên/lần", 1, "viên"),
    "Oxytocin": _d("5 UI/ml", TM, "1 ống/lần", 1, "ống"), "Methyldopa": _d("250 mg", U, "1 viên/lần", 3, "viên"),
    "Sắt fumarat + Acid folic": _d("200 mg/1 mg", U, "1 viên/lần", 1, "viên"),
    "Vitamin B6": _d("25 mg", U, "1 viên/lần", 2, "viên"), "Acid tranexamic": _d("500 mg", U, "1 viên/lần", 3, "viên"),
    "Clotrimazol (viên đặt)": _d("500 mg", "Đặt âm đạo", "1 viên/lần", 1, "viên"),
    # Huyết học - ung bướu
    "Acid folic": _d("5 mg", U, "1 viên/lần", 1, "viên"), "Deferasirox": _d("500 mg", U, "2 viên/lần", 1, "viên"),
    "Tamoxifen": _d("20 mg", U, "1 viên/lần", 1, "viên"), "Capecitabin": _d("500 mg", U, "3 viên/lần", 2, "viên"),
    "Sorafenib": _d("200 mg", U, "2 viên/lần", 2, "viên"), "Bicalutamid": _d("50 mg", U, "1 viên/lần", 1, "viên"),
    "Paclitaxel": _d("100 mg/16,7 ml", TRUYEN, "1 lọ/lần", 1, "lọ"), "Carboplatin": _d("450 mg/45 ml", TRUYEN, "1 lọ/lần", 1, "lọ"),
    "Morphin": _d("10 mg/ml", TDD, "1 ống/lần", 3, "ống"),
    # Da liễu - mắt - TMH - RHM - dịch truyền
    "Mometason (kem bôi)": _d("0,1%", "Bôi ngoài da", "Bôi 1 lần/ngày", 1, "tuýp", True),
    "Ketoconazol (kem bôi)": _d("2%", "Bôi ngoài da", "Bôi 2 lần/ngày", 2, "tuýp", True),
    "Acid fusidic (kem bôi)": _d("2%", "Bôi ngoài da", "Bôi 3 lần/ngày", 3, "tuýp", True),
    "Adapalen (gel)": _d("0,1%", "Bôi ngoài da", "Bôi 1 lần/ngày", 1, "tuýp", True),
    "Tobramycin (nhỏ mắt)": _d("0,3%", "Nhỏ mắt", "1 giọt/lần", 4, "lọ", True),
    "Timolol (nhỏ mắt)": _d("0,5%", "Nhỏ mắt", "1 giọt/lần", 2, "lọ", True),
    "Natri hyaluronat (nhỏ mắt)": _d("0,1%", "Nhỏ mắt", "1 giọt/lần", 4, "lọ", True),
    "Chlorhexidin (súc miệng)": _d("0,12%", "Súc miệng", "15 ml/lần", 2, "chai", True),
    "Natri clorid 0,9%": _d("500 ml", TRUYEN, "1 chai/lần", 2, "chai"),
    "Ringer lactat": _d("500 ml", TRUYEN, "1 chai/lần", 2, "chai"),
}


# =============================================================================
# 2b. BẢNG GIÁ (VND, mức tham khảo phục vụ mô phỏng)
# =============================================================================
GIA_XN = {  # giá một xét nghiệm
    "Glucose máu lúc đói": 21_500, "HbA1c": 101_000, "Creatinin máu": 21_500, "Ure máu": 21_500, "Acid uric máu": 21_500,
    "Cholesterol toàn phần": 26_900, "Triglycerid": 26_900, "LDL-C": 26_900, "AST (GOT)": 21_500, "ALT (GPT)": 21_500,
    "Bilirubin toàn phần": 21_500, "Albumin máu": 21_500, "Amylase máu": 21_500, "Natri máu": 29_000, "Kali máu": 29_000,
    "Calci toàn phần": 12_900, "Bạch cầu (WBC)": 15_000, "Hemoglobin": 15_000, "Tiểu cầu (PLT)": 15_000,
    "Hematocrit": 15_000, "MCV": 15_000, "Ferritin": 80_800, "INR": 63_200, "D-Dimer": 250_000, "CRP": 53_800,
    "Procalcitonin": 400_000, "Lactat máu": 80_000, "Troponin T hs": 150_000, "NT-proBNP": 420_000, "TSH": 59_200,
    "FT4": 64_600, "Bạch cầu niệu": 27_400, "Beta-hCG": 85_000, "Tải lượng HBV-DNA": 700_000,
    "Tải lượng HCV-RNA": 900_000, "AFP": 91_600, "CEA": 91_600, "CA 15-3": 140_000, "Cyfra 21-1": 120_000,
    "PSA toàn phần": 91_600, "SCC": 150_000,
}
GIA_THUOC = {  # giá một đơn vị (viên, gói, ống, lọ, bút, bình, tuýp, chai, bơm)
    "Amlodipin": 500, "Losartan": 1_200, "Valsartan": 3_500, "Perindopril": 2_500, "Hydroclorothiazid": 400,
    "Bisoprolol": 1_500, "Spironolacton": 1_500, "Furosemid": 300, "Digoxin": 600, "Rivaroxaban": 25_000,
    "Aspirin": 400, "Clopidogrel": 3_000, "Nitroglycerin": 1_800, "Enoxaparin": 85_000, "Atorvastatin": 1_500,
    "Rosuvastatin": 3_000, "Fenofibrat": 3_500, "Metformin": 700, "Gliclazid MR": 2_000, "Insulin glargine": 250_000,
    "Insulin hỗn hợp 30/70": 120_000, "Levothyroxin": 800, "Thiamazol": 900, "Allopurinol": 900, "Colchicin": 800,
    "Kali clorid": 1_000, "Glucose 30%": 3_000, "Orlistat": 15_000, "Salbutamol (bình xịt)": 75_000,
    "Budesonid + Formoterol": 300_000, "Acetylcystein": 1_500, "Cetirizin": 500, "Loratadin": 500,
    "Fexofenadin": 4_000, "Fluticason (xịt mũi)": 150_000, "Methylprednisolon": 2_500, "Dexamethason": 2_000,
    "Amoxicilin": 900, "Amoxicilin + Acid clavulanic": 7_000, "Cefuroxim": 6_000, "Azithromycin": 8_000,
    "Clarithromycin": 7_000, "Doxycyclin": 800, "Ciprofloxacin": 1_500, "Metronidazol": 400,
    "Spiramycin + Metronidazol": 2_500, "Ceftriaxon": 15_000, "Meropenem": 250_000, "Oseltamivir": 25_000,
    "Acyclovir": 1_500, "Tenofovir (TDF)": 6_000, "Sofosbuvir + Velpatasvir": 50_000, "RHZE (4FDC)": 2_500,
    "Omeprazol": 1_000, "Esomeprazol": 6_000, "Pantoprazol (tiêm)": 45_000, "Domperidon": 500, "Lactulose": 4_000,
    "Oresol": 2_000, "Ursodeoxycholic acid": 6_000, "Ondansetron": 5_000, "Paracetamol": 300, "Tramadol": 3_000,
    "Meloxicam": 800, "Celecoxib": 4_000, "Diclofenac": 600, "Eperison": 2_000, "Glucosamin": 5_000,
    "Alendronat": 20_000, "Calci carbonat + Vitamin D3": 2_000, "Methotrexat": 2_000, "Prednisolon": 300,
    "Valproat natri": 4_000, "Levetiracetam": 8_000, "Levodopa + Benserazid": 6_000, "Donepezil": 8_000,
    "Pregabalin": 7_000, "Betahistin": 2_500, "Flunarizin": 800, "Sertralin": 5_000, "Escitalopram": 8_000,
    "Olanzapin": 6_000, "Risperidon": 3_000, "Zolpidem": 4_000, "Diazepam": 500, "Thiamin (Vitamin B1)": 300,
    "Tamsulosin": 6_000, "Dutasterid": 15_000, "Oxytocin": 6_000, "Methyldopa": 1_500,
    "Sắt fumarat + Acid folic": 1_500, "Vitamin B6": 200, "Acid tranexamic": 2_500, "Clotrimazol (viên đặt)": 8_000,
    "Acid folic": 300, "Deferasirox": 60_000, "Tamoxifen": 4_000, "Capecitabin": 30_000, "Sorafenib": 250_000,
    "Bicalutamid": 40_000, "Paclitaxel": 1_200_000, "Carboplatin": 1_500_000, "Morphin": 6_000,
    "Mometason (kem bôi)": 60_000, "Ketoconazol (kem bôi)": 30_000, "Acid fusidic (kem bôi)": 70_000,
    "Adapalen (gel)": 120_000, "Tobramycin (nhỏ mắt)": 40_000, "Timolol (nhỏ mắt)": 45_000,
    "Natri hyaluronat (nhỏ mắt)": 60_000, "Chlorhexidin (súc miệng)": 40_000, "Natri clorid 0,9%": 12_000,
    "Ringer lactat": 15_000,
}
PHI_KHAM = {"Ngoại trú": 42_100, "Nội trú": 42_100, "Cấp cứu": 150_000}
PHI_KHAM_DICH_VU = 200_000          # phụ thu khám theo yêu cầu (BHYT không chi trả)
GIA_GIUONG_MAC_DINH = 220_000       # tiền giường/ngày
GIA_GIUONG = {"Hồi sức tích cực": 750_000, "Ngoại tổng hợp": 300_000, "Ngoại tiết niệu": 300_000,
              "Chấn thương chỉnh hình": 300_000, "Sản phụ khoa": 300_000, "Ung bướu": 280_000,
              "Nội tim mạch": 260_000, "Thần kinh": 260_000, "Nhi": 250_000}
# Hình thức thanh toán: tỉ lệ đầu kỳ (2020) và cuối kỳ (2025), nội suy tuyến tính theo thời gian (giả định)
HINH_THUC_TT = {"Tiền mặt": (0.78, 0.38), "Chuyển khoản, QR": (0.08, 0.40),
                "Thẻ ngân hàng": (0.10, 0.12), "Ví điện tử": (0.04, 0.10)}
SO_THU_NGAN = 60
MO_TA_LOI = {  # loai_loi -> (bảng, mô tả, cách phát hiện gợi ý)
    "ma_icd_khong_hop_le": ("nhap_vien, chan_doan_icd", "Mã ICD rác: rỗng, XYZ, I999, 123, N/A, ??",
                            "UDF chuẩn hóa trả về NULL / không khớp danh mục"),
    "chi_phi_bat_thuong": ("nhap_vien", "tong_chi_phi bị nhân 20-80 lần",
                           "tong_chi_phi <> tổng các khoản; IQR/z-score theo khoa; đối chiếu thanh_toan"),
    "chi_phi_am": ("nhap_vien", "tong_chi_phi âm", "tong_chi_phi < 0"),
    "thoi_gian_ra_truoc_vao": ("nhap_vien", "Hoán đổi thời gian vào/ra", "thoi_gian_ra < thoi_gian_vao"),
    "so_luong_khong_hop_le": ("don_thuoc", "so_luong <= 0", "so_luong <= 0"),
    "thanh_tien_sai": ("don_thuoc", "thanh_tien bị nhân 10", "thanh_tien <> so_luong * don_gia"),
    "gia_tri_phi_ly": ("xet_nghiem", "Kết quả bị nhân 100", "ket_qua vượt xa ngưỡng sinh lý"),
    "sdt_khong_chuan": ("benh_nhan", "Số điện thoại sai định dạng (+84, 84..., dấu chấm/cách/gạch, 11 số cũ)",
                        "không khớp regex ^0[35789][0-9]{8}$ hoặc ^02[0-9]{9}$"),
    "thieu_hoa_don": ("thanh_toan", "Lượt khám không có hóa đơn thanh toán",
                      "nhap_vien LEFT JOIN thanh_toan ... WHERE thanh_toan.ma_luot_kham IS NULL"),
    "thanh_toan_khong_khop": ("thanh_toan", "da_thu lệch khỏi thu_them - con_no",
                              "da_thu <> thu_them - con_no"),
}
NULL_CO_CHU_DICH = {  # (bảng.cột): khóa trong DIRTY - lỗi NULL không ghi vào _loi_da_cai vì đếm trực tiếp được
    "benh_nhan.so_dien_thoai": "bn_sdt_null", "benh_nhan.dia_chi": "bn_diachi_null",
    "benh_nhan.nhom_mau": "bn_nhommau_null", "benh_nhan.ngay_sinh": "bn_ngaysinh_null",
    "benh_nhan.gioi_tinh": "bn_gioi_null", "nhap_vien.ma_bac_si": "nv_bacsi_null",
    "nhap_vien.thoi_gian_ra (nội trú/cấp cứu)": "nv_ra_null", "don_thuoc.don_gia": "dt_gia_null",
    "xet_nghiem.ket_qua": "xn_kq_null", "xet_nghiem.don_vi": "xn_donvi_null",
}
TY_LE_BHYT = {"TE": 1.0, "HT": 0.95, "CN": 0.95, "HS": 0.8, "DN": 0.8, "GD": 0.8, "HC": 0.8}

# =============================================================================
# 3. KHOA và BỆNH (~100 mã ICD-10)
# =============================================================================
KHOA = ["Khám bệnh", "Nội tim mạch", "Nội tiết", "Hô hấp", "Tiêu hóa", "Thận - Tiết niệu", "Cơ xương khớp",
        "Thần kinh", "Truyền nhiễm", "Nhi", "Sản phụ khoa", "Ngoại tổng hợp", "Ngoại tiết niệu",
        "Chấn thương chỉnh hình", "Tai Mũi Họng", "Mắt", "Răng Hàm Mặt", "Da liễu", "Tâm thần",
        "Ung bướu", "Huyết học", "Hồi sức tích cực"]
# trẻ < 16 tuổi mắc bệnh thuộc các khoa này sẽ khám ở khoa Nhi
TO_NHI = {"Khám bệnh", "Nội tim mạch", "Nội tiết", "Hô hấp", "Tiêu hóa", "Thận - Tiết niệu", "Cơ xương khớp",
          "Thần kinh", "Truyền nhiễm", "Huyết học"}
SEASONS = {  # hệ số theo tháng 1..12
    None:       [1] * 12,
    "mua_mua":  [0.3, 0.3, 0.3, 0.4, 0.6, 2.5, 3.0, 3.0, 3.0, 3.0, 2.5, 0.8],
    "mua_lanh": [1.6, 1.6, 1.4, 1.0, 0.8, 0.7, 0.7, 0.7, 0.8, 1.0, 1.2, 1.6],
    "he":       [0.7, 0.7, 0.9, 1.3, 1.6, 1.6, 1.5, 1.3, 1.0, 0.8, 0.7, 0.7],
    "tcm":      [0.6, 0.8, 1.5, 1.8, 1.6, 0.8, 0.6, 0.8, 1.5, 1.8, 1.6, 1.0],   # tay chân miệng
}
DISEASES: dict[str, dict] = {}


def B(code, ten, khoa, *, man=False, prev=0.0, age=True, w=0.0, thuoc=(), xn=(), abn=None, noi_tru=0.0, los=3,
      gioi=None, tuoi=(0, 120), nhom=None, mua=None, cap_cuu=False, nguy_co=(), tu_vong=0.008):
    """man=True: bệnh mạn/bệnh nền (prev = tỉ lệ mắc ở ~60 tuổi, age=True tăng theo tuổi).
    man=False: bệnh cấp/lý do khám (w = trọng số). nhom: 'tre' | 'gia' tăng tần suất ở trẻ/người già."""
    DISEASES[code] = dict(ten=ten, khoa=khoa, man=man, prev=prev, age=age, w=w, thuoc=list(thuoc), xn=list(xn),
                          abn=abn or {}, noi_tru=noi_tru, los=los, gioi=gioi, tuoi=tuoi, nhom=nhom, mua=mua,
                          cap_cuu=cap_cuu, nguy_co=list(nguy_co), tu_vong=tu_vong)


L = "log10"  # giá trị xét nghiệm phân phối log10-normal: (L, mean_log10, sd_log10)

# ---------------- BỆNH MẠN TÍNH / BỆNH NỀN ----------------
B("I10", "Tăng huyết áp vô căn (nguyên phát)", "Nội tim mạch", man=True, prev=0.40, tuoi=(18, 120),
  thuoc=["Amlodipin", "Losartan", "Perindopril", "Hydroclorothiazid", "Valsartan"], xn=["Creatinin máu", "Kali máu", "Cholesterol toàn phần"], noi_tru=0.02, los=4)
B("I25.1", "Bệnh tim do xơ vữa động mạch", "Nội tim mạch", man=True, prev=0.08, tuoi=(35, 120),
  thuoc=["Aspirin", "Clopidogrel", "Atorvastatin", "Bisoprolol", "Nitroglycerin"], xn=["LDL-C", "Troponin T hs"], abn={"LDL-C": (3.8, 0.8)}, noi_tru=0.06, los=5)
B("I48", "Rung nhĩ và cuồng nhĩ", "Nội tim mạch", man=True, prev=0.03, tuoi=(40, 120),
  thuoc=["Rivaroxaban", "Bisoprolol", "Digoxin"], xn=["INR", "TSH", "Kali máu"], noi_tru=0.08, los=5)
B("I50.0", "Suy tim sung huyết", "Nội tim mạch", man=True, prev=0.04, tuoi=(40, 120),
  thuoc=["Furosemid", "Spironolacton", "Bisoprolol", "Perindopril"], xn=["NT-proBNP", "Creatinin máu", "Natri máu", "Kali máu"],
  abn={"NT-proBNP": (L, 3.4, 0.4)}, noi_tru=0.18, los=7, tu_vong=0.03)
B("E11.9", "Bệnh đái tháo đường không phụ thuộc insulin, không có biến chứng", "Nội tiết", man=True, prev=0.16, tuoi=(25, 120),
  thuoc=["Metformin", "Gliclazid MR", "Insulin glargine"], xn=["Glucose máu lúc đói", "HbA1c", "Creatinin máu"],
  abn={"Glucose máu lúc đói": (9.5, 2.5), "HbA1c": (8.2, 1.3)}, noi_tru=0.03, los=5)
B("E10.9", "Bệnh đái tháo đường phụ thuộc insulin, không có biến chứng", "Nội tiết", man=True, prev=0.004, age=False, tuoi=(5, 120),
  thuoc=["Insulin hỗn hợp 30/70", "Insulin glargine"], xn=["Glucose máu lúc đói", "HbA1c"],
  abn={"Glucose máu lúc đói": (11, 3), "HbA1c": (8.8, 1.5)}, noi_tru=0.06, los=5)
B("E78.5", "Tăng lipid máu, không xác định", "Nội tiết", man=True, prev=0.28, tuoi=(25, 120),
  thuoc=["Atorvastatin", "Rosuvastatin", "Fenofibrat"], xn=["Cholesterol toàn phần", "Triglycerid", "LDL-C", "ALT (GPT)"],
  abn={"Cholesterol toàn phần": (6.4, 0.8), "Triglycerid": (2.8, 0.9), "LDL-C": (4.3, 0.7)})
B("E03.9", "Suy giáp, không xác định", "Nội tiết", man=True, prev=0.03, age=False, tuoi=(18, 120),
  thuoc=["Levothyroxin"], xn=["TSH", "FT4"], abn={"TSH": (9.0, 3.0), "FT4": (9.0, 1.5)})
B("E05.0", "Nhiễm độc giáp với bướu giáp lan tỏa", "Nội tiết", man=True, prev=0.015, age=False, tuoi=(15, 80),
  thuoc=["Thiamazol", "Bisoprolol"], xn=["TSH", "FT4"], abn={"TSH": (0.05, 0.03), "FT4": (38, 8)}, noi_tru=0.02)
B("E66.9", "Béo phì, không xác định", "Nội tiết", man=True, prev=0.06, age=False, tuoi=(10, 120),
  thuoc=["Orlistat"], xn=["Glucose máu lúc đói", "Triglycerid", "ALT (GPT)"])
B("M10.9", "Bệnh gút, không xác định", "Cơ xương khớp", man=True, prev=0.04, gioi="Nam", tuoi=(25, 120),
  thuoc=["Allopurinol", "Colchicin", "Meloxicam"], xn=["Acid uric máu", "Creatinin máu"], abn={"Acid uric máu": (530, 70)})
B("J44.9", "Bệnh phổi tắc nghẽn mạn tính, không xác định", "Hô hấp", man=True, prev=0.06, tuoi=(40, 120),
  thuoc=["Budesonid + Formoterol", "Salbutamol (bình xịt)"], xn=["Bạch cầu (WBC)", "CRP"], noi_tru=0.06, los=7)
B("J45.9", "Hen phế quản, không xác định", "Hô hấp", man=True, prev=0.04, age=False, tuoi=(3, 120),
  thuoc=["Budesonid + Formoterol", "Salbutamol (bình xịt)"], xn=["Bạch cầu (WBC)"], noi_tru=0.04, los=4)
B("J30.4", "Viêm mũi dị ứng, không xác định", "Tai Mũi Họng", man=True, prev=0.08, age=False, tuoi=(5, 120),
  thuoc=["Fluticason (xịt mũi)", "Cetirizin", "Fexofenadin"])
B("J32.9", "Viêm xoang mạn, không xác định", "Tai Mũi Họng", man=True, prev=0.04, age=False, tuoi=(12, 120),
  thuoc=["Fluticason (xịt mũi)", "Amoxicilin + Acid clavulanic"], noi_tru=0.01)
B("N18.9", "Bệnh thận mạn, không xác định", "Thận - Tiết niệu", man=True, prev=0.06, tuoi=(30, 120),
  thuoc=["Furosemid", "Amlodipin", "Sắt fumarat + Acid folic"], xn=["Creatinin máu", "Ure máu", "Kali máu", "Hemoglobin"],
  abn={"Creatinin máu": (240, 80), "Ure máu": (14, 4), "Kali máu": (5.3, 0.4), "Hemoglobin": (105, 12)}, noi_tru=0.08, los=6, tu_vong=0.02)
B("N40", "Tăng sản tuyến tiền liệt", "Ngoại tiết niệu", man=True, prev=0.12, gioi="Nam", tuoi=(45, 120),
  thuoc=["Tamsulosin", "Dutasterid"], xn=["PSA toàn phần", "Creatinin máu"], abn={"PSA toàn phần": (4.5, 1.5)}, noi_tru=0.03, los=4)
B("K21.9", "Bệnh trào ngược dạ dày - thực quản không có viêm thực quản", "Tiêu hóa", man=True, prev=0.10, tuoi=(15, 120),
  thuoc=["Omeprazol", "Esomeprazol", "Domperidon"])
B("K76.0", "Gan nhiễm mỡ, không phân loại nơi khác", "Tiêu hóa", man=True, prev=0.10, tuoi=(20, 120),
  thuoc=["Ursodeoxycholic acid"], xn=["AST (GOT)", "ALT (GPT)", "Triglycerid"], abn={"ALT (GPT)": (58, 15), "AST (GOT)": (45, 12)})
B("K74.6", "Xơ gan khác và không xác định", "Tiêu hóa", man=True, prev=0.015, tuoi=(30, 120),
  thuoc=["Spironolacton", "Furosemid", "Lactulose"], xn=["Albumin máu", "Bilirubin toàn phần", "INR", "Tiểu cầu (PLT)"],
  abn={"Albumin máu": (28, 4), "Bilirubin toàn phần": (45, 20), "INR": (1.6, 0.25), "Tiểu cầu (PLT)": (95, 30)}, noi_tru=0.2, los=8, tu_vong=0.04)
B("B18.1", "Viêm gan virus B mạn, không có đồng nhiễm viêm gan virus D", "Truyền nhiễm", man=True, prev=0.07, age=False, tuoi=(10, 120),
  thuoc=["Tenofovir (TDF)"], xn=["AST (GOT)", "ALT (GPT)", "Tải lượng HBV-DNA", "AFP"],
  abn={"AST (GOT)": (65, 20), "ALT (GPT)": (80, 25), "Tải lượng HBV-DNA": (L, 4.5, 1.2)}, noi_tru=0.02, los=5)
B("B18.2", "Viêm gan virus C mạn", "Truyền nhiễm", man=True, prev=0.01, age=False, tuoi=(18, 120),
  thuoc=["Sofosbuvir + Velpatasvir"], xn=["ALT (GPT)", "Tải lượng HCV-RNA"], abn={"ALT (GPT)": (70, 20), "Tải lượng HCV-RNA": (L, 5.5, 0.8)})
B("M17.9", "Thoái hóa khớp gối, không đặc hiệu", "Cơ xương khớp", man=True, prev=0.14, tuoi=(40, 120),
  thuoc=["Meloxicam", "Glucosamin", "Paracetamol", "Celecoxib"], xn=["CRP"], noi_tru=0.01, los=3)
B("M47.9", "Thoái hóa cột sống, không đặc hiệu", "Cơ xương khớp", man=True, prev=0.12, tuoi=(35, 120),
  thuoc=["Eperison", "Meloxicam", "Pregabalin"])
B("M81.0", "Loãng xương sau mãn kinh", "Cơ xương khớp", man=True, prev=0.15, gioi="Nữ", tuoi=(50, 120),
  thuoc=["Alendronat", "Calci carbonat + Vitamin D3"], xn=["Calci toàn phần"])
B("M06.9", "Viêm khớp dạng thấp, không xác định", "Cơ xương khớp", man=True, prev=0.01, age=False, tuoi=(20, 120),
  thuoc=["Methotrexat", "Prednisolon", "Acid folic"], xn=["CRP", "ALT (GPT)"], abn={"CRP": (18, 8)}, noi_tru=0.02)
B("G40.9", "Động kinh, không xác định", "Thần kinh", man=True, prev=0.008, age=False, tuoi=(1, 120),
  thuoc=["Valproat natri", "Levetiracetam"], xn=["ALT (GPT)"], noi_tru=0.05, los=4)
B("G20", "Bệnh Parkinson", "Thần kinh", man=True, prev=0.008, tuoi=(55, 120), thuoc=["Levodopa + Benserazid"])
B("F03", "Sa sút trí tuệ không xác định", "Tâm thần", man=True, prev=0.015, tuoi=(65, 120), thuoc=["Donepezil"])
B("F32.9", "Giai đoạn trầm cảm, không xác định", "Tâm thần", man=True, prev=0.03, age=False, tuoi=(13, 120),
  thuoc=["Sertralin", "Escitalopram"], noi_tru=0.02, los=10)
B("F41.1", "Rối loạn lo âu lan tỏa", "Tâm thần", man=True, prev=0.03, age=False, tuoi=(13, 120), thuoc=["Escitalopram", "Diazepam"])
B("F20.9", "Tâm thần phân liệt, không xác định", "Tâm thần", man=True, prev=0.004, age=False, tuoi=(16, 120),
  thuoc=["Olanzapin", "Risperidon"], noi_tru=0.15, los=21)
B("F10.2", "Rối loạn tâm thần và hành vi do rượu: hội chứng nghiện", "Tâm thần", man=True, prev=0.03, age=False, gioi="Nam", tuoi=(20, 120),
  thuoc=["Thiamin (Vitamin B1)", "Diazepam"], xn=["AST (GOT)", "ALT (GPT)"], abn={"AST (GOT)": (75, 25)}, noi_tru=0.08, los=10)
B("H40.9", "Glôcôm, không xác định", "Mắt", man=True, prev=0.02, tuoi=(40, 120), thuoc=["Timolol (nhỏ mắt)"])
B("H25.9", "Đục thể thủy tinh tuổi già, không xác định", "Mắt", man=True, prev=0.10, tuoi=(50, 120),
  thuoc=["Natri hyaluronat (nhỏ mắt)"], noi_tru=0.15, los=1)
B("D50.9", "Thiếu máu thiếu sắt, không xác định", "Huyết học", man=True, prev=0.05, age=False, gioi="Nữ", tuoi=(12, 120),
  thuoc=["Sắt fumarat + Acid folic"], xn=["Hemoglobin", "MCV", "Ferritin"], abn={"Hemoglobin": (98, 10), "MCV": (72, 5), "Ferritin": (12, 6)})
B("D56.9", "Bệnh Thalassemia, không xác định", "Huyết học", man=True, prev=0.01, age=False,
  thuoc=["Acid folic", "Deferasirox"], xn=["Hemoglobin", "MCV", "Ferritin"], abn={"Hemoglobin": (90, 12), "MCV": (66, 5), "Ferritin": (L, 3.1, 0.3)}, noi_tru=0.1, los=3)
B("L40.0", "Vảy nến thể thông thường", "Da liễu", man=True, prev=0.01, age=False, tuoi=(10, 120), thuoc=["Mometason (kem bôi)", "Methotrexat"])
B("L20.9", "Viêm da cơ địa, không xác định", "Da liễu", man=True, prev=0.03, age=False, thuoc=["Mometason (kem bôi)", "Cetirizin"])
B("C50.9", "U ác của vú, không xác định", "Ung bướu", man=True, prev=0.008, gioi="Nữ", tuoi=(30, 120),
  thuoc=["Tamoxifen", "Paclitaxel", "Ondansetron"], xn=["CA 15-3", "CEA", "Bạch cầu (WBC)"], abn={"CA 15-3": (55, 20)}, noi_tru=0.3, los=3, tu_vong=0.03)
B("C34.9", "U ác của phế quản hoặc phổi, không xác định", "Ung bướu", man=True, prev=0.005, tuoi=(40, 120),
  thuoc=["Carboplatin", "Paclitaxel", "Ondansetron", "Morphin"], xn=["Cyfra 21-1", "CEA", "Bạch cầu (WBC)"],
  abn={"Cyfra 21-1": (8, 3), "CEA": (12, 6)}, noi_tru=0.4, los=5, tu_vong=0.08)
B("C22.0", "Ung thư biểu mô tế bào gan", "Ung bướu", man=True, prev=0.005, tuoi=(35, 120),
  thuoc=["Sorafenib", "Morphin"], xn=["AFP", "AST (GOT)", "ALT (GPT)", "Bilirubin toàn phần"], abn={"AFP": (L, 2.8, 0.8)}, noi_tru=0.4, los=6, tu_vong=0.08)
B("C18.9", "U ác của đại tràng, không xác định", "Ung bướu", man=True, prev=0.004, tuoi=(40, 120),
  thuoc=["Capecitabin", "Ondansetron"], xn=["CEA", "Hemoglobin"], abn={"CEA": (15, 8), "Hemoglobin": (105, 12)}, noi_tru=0.3, los=5, tu_vong=0.05)
B("C16.9", "U ác của dạ dày, không xác định", "Ung bướu", man=True, prev=0.004, tuoi=(40, 120),
  thuoc=["Capecitabin", "Ondansetron", "Pantoprazol (tiêm)"], xn=["CEA", "Hemoglobin"], abn={"CEA": (10, 5)}, noi_tru=0.3, los=5, tu_vong=0.05)
B("C53.9", "U ác cổ tử cung, không xác định", "Ung bướu", man=True, prev=0.003, gioi="Nữ", tuoi=(25, 120),
  thuoc=["Carboplatin", "Paclitaxel", "Ondansetron"], xn=["SCC", "Hemoglobin"], abn={"SCC": (4, 2)}, noi_tru=0.3, los=4, tu_vong=0.04)
B("C61", "U ác của tuyến tiền liệt", "Ung bướu", man=True, prev=0.006, gioi="Nam", tuoi=(50, 120),
  thuoc=["Bicalutamid"], xn=["PSA toàn phần"], abn={"PSA toàn phần": (L, 1.6, 0.5)}, noi_tru=0.1, los=4, tu_vong=0.03)
B("C73", "U ác của tuyến giáp", "Ung bướu", man=True, prev=0.004, age=False, tuoi=(18, 120),
  thuoc=["Levothyroxin"], xn=["TSH", "FT4"], noi_tru=0.1, los=4)

# ---------------- BỆNH CẤP TÍNH / LÝ DO KHÁM ----------------
B("Z00.0", "Khám sức khỏe tổng quát", "Khám bệnh", w=12, tuoi=(16, 120),
  xn=["Glucose máu lúc đói", "Cholesterol toàn phần", "ALT (GPT)", "Creatinin máu", "Bạch cầu (WBC)", "Hemoglobin"])
B("R42", "Choáng váng và chóng mặt", "Khám bệnh", w=4, nhom="gia", thuoc=["Betahistin", "Flunarizin"])
B("R00.2", "Đánh trống ngực", "Nội tim mạch", w=1.5, tuoi=(16, 120), thuoc=["Bisoprolol"], xn=["TSH", "Kali máu"])
# Hô hấp - TMH
B("J06.9", "Nhiễm trùng đường hô hấp trên cấp, không xác định", "Hô hấp", w=18, nhom="tre", mua="mua_lanh",
  thuoc=["Paracetamol", "Amoxicilin", "Cetirizin"], xn=["Bạch cầu (WBC)", "CRP"], abn={"Bạch cầu (WBC)": (11.0, 2.0), "CRP": (12, 6)}, noi_tru=0.005)
B("J20.9", "Viêm phế quản cấp, không xác định", "Hô hấp", w=6, mua="mua_lanh",
  thuoc=["Acetylcystein", "Amoxicilin + Acid clavulanic", "Paracetamol"], xn=["Bạch cầu (WBC)", "CRP"], abn={"CRP": (15, 8)}, noi_tru=0.03)
B("J18.9", "Viêm phổi, không xác định", "Hô hấp", w=4, nhom="gia", mua="mua_lanh",
  thuoc=["Ceftriaxon", "Azithromycin", "Paracetamol"], xn=["Bạch cầu (WBC)", "CRP", "Procalcitonin"],
  abn={"Bạch cầu (WBC)": (15, 4), "CRP": (80, 40), "Procalcitonin": (L, -0.2, 0.5)}, noi_tru=0.6, los=7, tu_vong=0.02)
B("J44.1", "Bệnh phổi tắc nghẽn mạn tính có đợt cấp, không xác định", "Hô hấp", w=0.2, tuoi=(40, 120), nguy_co=["J44.9"],
  thuoc=["Methylprednisolon", "Salbutamol (bình xịt)", "Ceftriaxon"], xn=["Bạch cầu (WBC)", "CRP"], abn={"CRP": (35, 20)}, noi_tru=0.8, los=8, tu_vong=0.02)
B("J21.9", "Viêm tiểu phế quản cấp, không xác định", "Nhi", w=3, tuoi=(0, 2), mua="mua_lanh",
  thuoc=["Salbutamol (bình xịt)", "Natri clorid 0,9%"], xn=["Bạch cầu (WBC)", "CRP"], noi_tru=0.35, los=4)
B("J11.1", "Cúm có biểu hiện hô hấp khác, virus không được định danh", "Hô hấp", w=4, mua="mua_lanh",
  thuoc=["Oseltamivir", "Paracetamol"], xn=["Bạch cầu (WBC)"], abn={"Bạch cầu (WBC)": (4.5, 1.2)}, noi_tru=0.05)
B("U07.1", "COVID-19, đã xác định virus", "Truyền nhiễm", w=2.5, mua="mua_lanh",
  thuoc=["Paracetamol", "Dexamethason"], xn=["CRP", "D-Dimer", "Bạch cầu (WBC)"], abn={"CRP": (25, 15), "D-Dimer": (L, 2.9, 0.3)}, noi_tru=0.15, los=7, tu_vong=0.015)
B("A15.0", "Lao phổi, xác nhận bằng xét nghiệm vi khuẩn học", "Truyền nhiễm", w=0.6, tuoi=(15, 120),
  thuoc=["RHZE (4FDC)"], xn=["ALT (GPT)", "Bạch cầu (WBC)", "CRP"], abn={"CRP": (30, 15)}, noi_tru=0.25, los=14)
B("J02.9", "Viêm họng cấp, không xác định", "Tai Mũi Họng", w=10, nhom="tre", mua="mua_lanh", thuoc=["Amoxicilin", "Paracetamol"])
B("J03.9", "Viêm amidan cấp, không xác định", "Tai Mũi Họng", w=5, nhom="tre", thuoc=["Amoxicilin + Acid clavulanic", "Paracetamol"])
B("J01.9", "Viêm xoang cấp, không xác định", "Tai Mũi Họng", w=4, tuoi=(5, 120), thuoc=["Amoxicilin + Acid clavulanic", "Fluticason (xịt mũi)"])
B("H66.9", "Viêm tai giữa, không xác định", "Tai Mũi Họng", w=3, nhom="tre", tuoi=(0, 70), thuoc=["Amoxicilin + Acid clavulanic", "Paracetamol"])
# Tiêu hóa - Ngoại
B("A09", "Tiêu chảy và viêm dạ dày ruột do nhiễm trùng", "Tiêu hóa", w=7, nhom="tre", mua="he",
  thuoc=["Oresol", "Ciprofloxacin", "Metronidazol"], xn=["Bạch cầu (WBC)", "Natri máu", "Kali máu"], abn={"Bạch cầu (WBC)": (12, 2.5)}, noi_tru=0.08, los=3)
B("A08.0", "Viêm ruột do Rotavirus", "Nhi", w=2.5, tuoi=(0, 5), mua="mua_lanh", thuoc=["Oresol"], xn=["Natri máu", "Kali máu"], noi_tru=0.3, los=3)
B("K29.7", "Viêm dạ dày, không xác định", "Tiêu hóa", w=9, tuoi=(12, 120), thuoc=["Omeprazol", "Esomeprazol", "Domperidon"])
B("K25.9", "Loét dạ dày, không xác định là cấp hay mạn, không có chảy máu hoặc thủng", "Tiêu hóa", w=2.5, tuoi=(16, 120),
  thuoc=["Esomeprazol", "Clarithromycin", "Amoxicilin"], xn=["Hemoglobin"], noi_tru=0.03)
B("K92.2", "Xuất huyết tiêu hóa, không xác định", "Tiêu hóa", w=0.6, tuoi=(18, 120), nhom="gia", cap_cuu=True, nguy_co=["K74.6", "K25.9"],
  thuoc=["Pantoprazol (tiêm)", "Natri clorid 0,9%", "Acid tranexamic"], xn=["Hemoglobin", "Hematocrit", "INR"],
  abn={"Hemoglobin": (82, 15), "Hematocrit": (26, 4)}, noi_tru=0.95, los=6, tu_vong=0.04)
B("K85.9", "Viêm tụy cấp, không xác định", "Tiêu hóa", w=0.5, tuoi=(18, 120), cap_cuu=True, nguy_co=["E78.5", "F10.2"],
  thuoc=["Ringer lactat", "Pantoprazol (tiêm)", "Paracetamol"], xn=["Amylase máu", "Bạch cầu (WBC)", "CRP", "Triglycerid"],
  abn={"Amylase máu": (L, 2.9, 0.3), "Bạch cầu (WBC)": (14, 3)}, noi_tru=1.0, los=7, tu_vong=0.03)
B("K59.0", "Táo bón", "Tiêu hóa", w=3, thuoc=["Lactulose"])
B("K35.8", "Viêm ruột thừa cấp, khác và không xác định", "Ngoại tổng hợp", w=1.0, tuoi=(5, 120), cap_cuu=True,
  thuoc=["Ceftriaxon", "Metronidazol", "Paracetamol", "Natri clorid 0,9%"], xn=["Bạch cầu (WBC)", "CRP"],
  abn={"Bạch cầu (WBC)": (14, 3), "CRP": (60, 30)}, noi_tru=1.0, los=4)
B("K80.2", "Sỏi túi mật không có viêm túi mật", "Ngoại tổng hợp", w=1.5, tuoi=(25, 120), thuoc=["Ursodeoxycholic acid", "Paracetamol"],
  xn=["AST (GOT)", "ALT (GPT)", "Bilirubin toàn phần"], noi_tru=0.2, los=3)
B("K81.0", "Viêm túi mật cấp", "Ngoại tổng hợp", w=0.6, tuoi=(25, 120), cap_cuu=True, thuoc=["Ceftriaxon", "Metronidazol", "Paracetamol"],
  xn=["Bạch cầu (WBC)", "CRP", "Bilirubin toàn phần"], abn={"Bạch cầu (WBC)": (13.5, 3), "CRP": (70, 30), "Bilirubin toàn phần": (28, 10)}, noi_tru=1.0, los=5)
B("K40.9", "Thoát vị bẹn một bên hoặc không xác định, không có tắc hoặc hoại thư", "Ngoại tổng hợp", w=1.0, thuoc=["Paracetamol"], noi_tru=0.5, los=2)
B("K56.6", "Tắc ruột khác và không xác định", "Ngoại tổng hợp", w=0.3, tuoi=(18, 120), cap_cuu=True,
  thuoc=["Natri clorid 0,9%", "Ceftriaxon"], xn=["Bạch cầu (WBC)", "Natri máu", "Kali máu"], abn={"Kali máu": (3.1, 0.3)}, noi_tru=1.0, los=7, tu_vong=0.02)
B("K64.9", "Trĩ, không xác định", "Ngoại tổng hợp", w=3, tuoi=(18, 120), thuoc=["Lactulose", "Diclofenac"], noi_tru=0.1, los=2)
# Thận - tiết niệu
B("N39.0", "Nhiễm khuẩn hệ tiết niệu, vị trí không xác định", "Thận - Tiết niệu", w=5,
  thuoc=["Ciprofloxacin", "Cefuroxim"], xn=["Bạch cầu niệu", "Bạch cầu (WBC)", "CRP"],
  abn={"Bạch cầu niệu": (250, 150), "Bạch cầu (WBC)": (11.5, 2.0), "CRP": (25, 15)}, noi_tru=0.08, los=4)
B("N10", "Viêm thận bể thận cấp", "Thận - Tiết niệu", w=0.8, tuoi=(10, 120), thuoc=["Ceftriaxon", "Paracetamol"],
  xn=["Bạch cầu niệu", "Bạch cầu (WBC)", "CRP", "Creatinin máu"], abn={"Bạch cầu niệu": (400, 150), "Bạch cầu (WBC)": (15, 3), "CRP": (90, 40)}, noi_tru=0.7, los=6)
B("N17.9", "Suy thận cấp, không xác định", "Thận - Tiết niệu", w=0.3, tuoi=(18, 120), nhom="gia", nguy_co=["N18.9", "E11.9", "I50.0"],
  thuoc=["Natri clorid 0,9%", "Furosemid"], xn=["Creatinin máu", "Ure máu", "Kali máu"],
  abn={"Creatinin máu": (380, 120), "Ure máu": (22, 6), "Kali máu": (5.8, 0.5)}, noi_tru=1.0, los=9, tu_vong=0.05)
B("N20.0", "Sỏi thận", "Ngoại tiết niệu", w=3, tuoi=(18, 120), thuoc=["Tamsulosin", "Diclofenac", "Paracetamol"],
  xn=["Creatinin máu", "Bạch cầu niệu", "Acid uric máu"], noi_tru=0.15, los=3)
# Truyền nhiễm
B("A97", "Sốt xuất huyết Dengue", "Truyền nhiễm", w=4, nhom="tre", mua="mua_mua", thuoc=["Paracetamol", "Ringer lactat"],
  xn=["Tiểu cầu (PLT)", "Hematocrit", "Bạch cầu (WBC)", "AST (GOT)"],
  abn={"Tiểu cầu (PLT)": (70, 35), "Hematocrit": (47, 3), "Bạch cầu (WBC)": (3.2, 0.8), "AST (GOT)": (95, 40)}, noi_tru=0.4, los=5, tu_vong=0.002)
B("B08.4", "Viêm miệng có mụn nước do Enterovirus kèm phát ban (tay chân miệng)", "Nhi", w=3, tuoi=(0, 6), mua="tcm",
  thuoc=["Paracetamol"], xn=["Bạch cầu (WBC)", "Glucose máu lúc đói"], noi_tru=0.15, los=4)
B("B01.9", "Thủy đậu không có biến chứng", "Truyền nhiễm", w=1.2, nhom="tre", tuoi=(0, 50), mua="he", thuoc=["Acyclovir", "Paracetamol"])
B("B05.9", "Sởi không có biến chứng", "Truyền nhiễm", w=0.5, tuoi=(0, 15), mua="he", thuoc=["Paracetamol", "Vitamin B6"], noi_tru=0.2, los=5)
B("B26.9", "Quai bị không có biến chứng", "Truyền nhiễm", w=0.5, tuoi=(3, 30), thuoc=["Paracetamol"])
B("A01.0", "Bệnh thương hàn", "Truyền nhiễm", w=0.2, mua="he", thuoc=["Ceftriaxon", "Azithromycin"],
  xn=["Bạch cầu (WBC)", "CRP", "AST (GOT)"], abn={"CRP": (60, 25)}, noi_tru=0.8, los=8)
B("A41.9", "Nhiễm khuẩn huyết, không xác định", "Hồi sức tích cực", w=0.25, nhom="gia", cap_cuu=True,
  nguy_co=["E11.9", "N18.9", "K74.6", "C34.9", "C22.0"], thuoc=["Meropenem", "Natri clorid 0,9%", "Paracetamol"],
  xn=["Bạch cầu (WBC)", "CRP", "Procalcitonin", "Lactat máu", "Creatinin máu"],
  abn={"Bạch cầu (WBC)": (19, 6), "CRP": (180, 60), "Procalcitonin": (L, 1.0, 0.5), "Lactat máu": (4.2, 1.5)}, noi_tru=1.0, los=12, tu_vong=0.20)
# Tim mạch - thần kinh
B("I21.9", "Nhồi máu cơ tim cấp, không xác định", "Nội tim mạch", w=0.5, tuoi=(30, 120), nhom="gia", cap_cuu=True,
  nguy_co=["I10", "E11.9", "I25.1", "E78.5"], thuoc=["Aspirin", "Clopidogrel", "Atorvastatin", "Enoxaparin"],
  xn=["Troponin T hs", "Creatinin máu", "Cholesterol toàn phần"], abn={"Troponin T hs": (L, 3.0, 0.5)}, noi_tru=1.0, los=7, tu_vong=0.06)
B("I20.0", "Cơn đau thắt ngực không ổn định", "Nội tim mạch", w=0.6, tuoi=(35, 120), nhom="gia", cap_cuu=True,
  nguy_co=["I10", "E11.9", "I25.1", "E78.5"], thuoc=["Aspirin", "Clopidogrel", "Nitroglycerin", "Enoxaparin"],
  xn=["Troponin T hs", "LDL-C"], noi_tru=0.9, los=5)
B("I26.9", "Thuyên tắc phổi không có tâm phế cấp", "Hô hấp", w=0.1, tuoi=(25, 120), cap_cuu=True, nguy_co=["C34.9", "C50.9", "S72.0"],
  thuoc=["Enoxaparin", "Rivaroxaban"], xn=["D-Dimer", "Troponin T hs"], abn={"D-Dimer": (L, 3.4, 0.3)}, noi_tru=1.0, los=8, tu_vong=0.05)
B("I63.9", "Nhồi máu não, không xác định", "Thần kinh", w=0.6, tuoi=(30, 120), nhom="gia", cap_cuu=True, nguy_co=["I10", "E11.9", "E78.5", "I48"],
  thuoc=["Aspirin", "Clopidogrel", "Atorvastatin"], xn=["Glucose máu lúc đói", "Cholesterol toàn phần", "Creatinin máu", "INR"], noi_tru=1.0, los=10, tu_vong=0.07)
B("I61.9", "Xuất huyết nội não, không xác định", "Thần kinh", w=0.15, tuoi=(30, 120), nhom="gia", cap_cuu=True, nguy_co=["I10"],
  thuoc=["Natri clorid 0,9%", "Paracetamol"], xn=["INR", "Tiểu cầu (PLT)", "Glucose máu lúc đói"], noi_tru=1.0, los=14, tu_vong=0.15)
B("G45.9", "Cơn thiếu máu não thoáng qua, không xác định", "Thần kinh", w=0.4, tuoi=(40, 120), nhom="gia", nguy_co=["I10", "I48"],
  thuoc=["Aspirin", "Atorvastatin"], xn=["Glucose máu lúc đói", "LDL-C"], noi_tru=0.5, los=3)
B("G43.9", "Migraine, không xác định", "Thần kinh", w=3, tuoi=(10, 70), thuoc=["Paracetamol", "Flunarizin"])
B("R51", "Đau đầu", "Thần kinh", w=4, thuoc=["Paracetamol"])
B("G51.0", "Liệt Bell", "Thần kinh", w=0.4, tuoi=(5, 120), thuoc=["Prednisolon", "Acyclovir"])
# Cơ xương khớp - chấn thương
B("M54.5", "Đau vùng thắt lưng", "Cơ xương khớp", w=7, tuoi=(16, 120), thuoc=["Meloxicam", "Eperison", "Paracetamol"])
B("M54.2", "Đau vùng cổ", "Cơ xương khớp", w=3, tuoi=(16, 120), thuoc=["Eperison", "Celecoxib"])
B("M75.0", "Viêm dính bao khớp vai", "Cơ xương khớp", w=1.2, tuoi=(40, 120), thuoc=["Meloxicam", "Paracetamol"])
B("S52.5", "Gãy đầu dưới xương quay", "Chấn thương chỉnh hình", w=1.2, cap_cuu=True, thuoc=["Paracetamol", "Meloxicam"], xn=["Hemoglobin"], noi_tru=0.5, los=3)
B("S72.0", "Gãy cổ xương đùi", "Chấn thương chỉnh hình", w=0.3, tuoi=(55, 120), nhom="gia", cap_cuu=True, nguy_co=["M81.0"],
  thuoc=["Paracetamol", "Enoxaparin", "Tramadol"], xn=["Hemoglobin", "INR"], noi_tru=1.0, los=9, tu_vong=0.03)
B("S82.2", "Gãy thân xương chày", "Chấn thương chỉnh hình", w=0.5, tuoi=(5, 120), cap_cuu=True, thuoc=["Paracetamol", "Tramadol", "Cefuroxim"],
  xn=["Hemoglobin"], noi_tru=0.9, los=6)
B("S42.0", "Gãy xương đòn", "Chấn thương chỉnh hình", w=0.6, cap_cuu=True, thuoc=["Paracetamol", "Meloxicam"], noi_tru=0.3, los=3)
B("S06.0", "Chấn động não", "Chấn thương chỉnh hình", w=0.8, cap_cuu=True, thuoc=["Paracetamol"], noi_tru=0.5, los=2)
B("S93.4", "Bong gân và căng dây chằng cổ chân", "Chấn thương chỉnh hình", w=2.5, tuoi=(5, 120), thuoc=["Meloxicam", "Paracetamol"])
B("T14.1", "Vết thương hở ở vùng cơ thể không xác định", "Chấn thương chỉnh hình", w=2.5, cap_cuu=True, thuoc=["Cefuroxim", "Paracetamol"])
# Sản phụ khoa
B("Z34.9", "Theo dõi thai bình thường, không xác định", "Sản phụ khoa", w=6, gioi="Nữ", tuoi=(18, 44),
  thuoc=["Sắt fumarat + Acid folic"], xn=["Hemoglobin", "Glucose máu lúc đói", "Beta-hCG"], abn={"Beta-hCG": (L, 4.5, 0.6)})
B("O80", "Đẻ thường một thai", "Sản phụ khoa", w=0.9, gioi="Nữ", tuoi=(18, 44), thuoc=["Oxytocin", "Sắt fumarat + Acid folic"],
  xn=["Hemoglobin", "Tiểu cầu (PLT)"], noi_tru=1.0, los=3, tu_vong=0.0003)
B("O82", "Đẻ một thai bằng mổ lấy thai", "Sản phụ khoa", w=0.8, gioi="Nữ", tuoi=(18, 44), thuoc=["Oxytocin", "Cefuroxim", "Paracetamol"],
  xn=["Hemoglobin", "Tiểu cầu (PLT)"], noi_tru=1.0, los=5, tu_vong=0.0005)
B("O21.0", "Nôn nghén nhẹ", "Sản phụ khoa", w=1.0, gioi="Nữ", tuoi=(18, 44), thuoc=["Vitamin B6"], xn=["Kali máu"], noi_tru=0.1, los=2)
B("O24.4", "Đái tháo đường phát sinh trong thời kỳ có thai", "Sản phụ khoa", w=0.5, gioi="Nữ", tuoi=(18, 44),
  thuoc=["Insulin glargine"], xn=["Glucose máu lúc đói", "HbA1c"], abn={"Glucose máu lúc đói": (6.8, 1.0)})
B("O14.9", "Tiền sản giật, không xác định", "Sản phụ khoa", w=0.25, gioi="Nữ", tuoi=(18, 44), thuoc=["Methyldopa"],
  xn=["Tiểu cầu (PLT)", "AST (GOT)", "Creatinin máu"], noi_tru=0.9, los=5)
B("N83.2", "Nang buồng trứng khác và không xác định", "Sản phụ khoa", w=1.2, gioi="Nữ", tuoi=(15, 55), noi_tru=0.1, los=2)
B("D25.9", "U cơ trơn tử cung, không xác định", "Sản phụ khoa", w=1.0, gioi="Nữ", tuoi=(25, 60), thuoc=["Acid tranexamic"], xn=["Hemoglobin"], noi_tru=0.15, los=4)
B("N76.0", "Viêm âm đạo cấp", "Sản phụ khoa", w=2.5, gioi="Nữ", tuoi=(15, 70), thuoc=["Clotrimazol (viên đặt)", "Metronidazol"])
B("N94.6", "Đau bụng kinh, không xác định", "Sản phụ khoa", w=1.5, gioi="Nữ", tuoi=(12, 50), thuoc=["Paracetamol", "Meloxicam"])
# Mắt - RHM - Da liễu - Tâm thần - Huyết học - Nội tiết cấp
B("H10.9", "Viêm kết mạc, không xác định", "Mắt", w=4, mua="he", thuoc=["Tobramycin (nhỏ mắt)"])
B("H52.1", "Cận thị", "Mắt", w=3, tuoi=(6, 40), thuoc=["Natri hyaluronat (nhỏ mắt)"])
B("K02.9", "Sâu răng, không xác định", "Răng Hàm Mặt", w=5, thuoc=["Paracetamol"])
B("K05.1", "Viêm lợi mạn", "Răng Hàm Mặt", w=3, tuoi=(12, 120), thuoc=["Chlorhexidin (súc miệng)", "Spiramycin + Metronidazol"])
B("K04.7", "Áp xe quanh chóp răng không có lỗ rò", "Răng Hàm Mặt", w=1.5, tuoi=(6, 120), thuoc=["Spiramycin + Metronidazol", "Paracetamol"])
B("K01.1", "Răng mọc ngầm", "Răng Hàm Mặt", w=1.5, tuoi=(16, 40), thuoc=["Amoxicilin", "Paracetamol"])
B("L50.9", "Mày đay, không xác định", "Da liễu", w=3, thuoc=["Loratadin", "Cetirizin"])
B("L70.0", "Trứng cá thông thường", "Da liễu", w=2.5, tuoi=(12, 35), thuoc=["Adapalen (gel)", "Doxycyclin"])
B("B35.4", "Nấm da thân", "Da liễu", w=2, mua="he", thuoc=["Ketoconazol (kem bôi)"])
B("L01.0", "Chốc", "Da liễu", w=1, nhom="tre", mua="he", thuoc=["Acid fusidic (kem bôi)"])
B("B02.9", "Zona không có biến chứng", "Da liễu", w=1, nhom="gia", tuoi=(20, 120), thuoc=["Acyclovir", "Pregabalin"])
B("F51.0", "Mất ngủ không thực tổn", "Tâm thần", w=2, tuoi=(18, 120), thuoc=["Zolpidem"])
B("D69.6", "Giảm tiểu cầu, không xác định", "Huyết học", w=0.4, thuoc=["Prednisolon"], xn=["Tiểu cầu (PLT)"], abn={"Tiểu cầu (PLT)": (60, 25)}, noi_tru=0.3, los=5)
B("E87.6", "Hạ kali máu", "Nội tiết", w=0.4, tuoi=(16, 120), thuoc=["Kali clorid"], xn=["Kali máu", "Natri máu"], abn={"Kali máu": (2.9, 0.3)}, noi_tru=0.5, los=3)
B("E16.2", "Hạ đường huyết, không xác định", "Nội tiết", w=0.15, tuoi=(16, 120), cap_cuu=True, nguy_co=["E11.9", "E10.9"],
  thuoc=["Glucose 30%"], xn=["Glucose máu lúc đói"], abn={"Glucose máu lúc đói": (2.6, 0.5)}, noi_tru=0.6, los=2)

# ---------------- PHẪU THUẬT / THỦ THUẬT: mã bệnh -> (tên, giá, xác suất thực hiện, làm được ở ngoại trú?) ----------------
THU_THUAT = {
    "K35.8": ("Phẫu thuật nội soi cắt ruột thừa", 4_500_000, 0.95, False),
    "K80.2": ("Phẫu thuật nội soi cắt túi mật", 6_000_000, 0.90, False),
    "K81.0": ("Phẫu thuật nội soi cắt túi mật", 6_500_000, 0.80, False),
    "K40.9": ("Phẫu thuật điều trị thoát vị bẹn", 3_500_000, 0.90, False),
    "K56.6": ("Phẫu thuật gỡ dính, giải phóng tắc ruột", 5_500_000, 0.60, False),
    "K64.9": ("Phẫu thuật cắt trĩ", 2_000_000, 0.80, False),
    "S72.0": ("Phẫu thuật thay khớp háng", 45_000_000, 0.70, False),
    "S82.2": ("Kết hợp xương chày bằng nẹp vít", 9_000_000, 0.85, False),
    "S52.5": ("Nắn chỉnh, bó bột / kết hợp xương quay", 2_500_000, 0.80, True),
    "S42.0": ("Kết hợp xương đòn", 4_000_000, 0.50, False),
    "O80": ("Đỡ đẻ thường", 2_500_000, 1.00, False),
    "O82": ("Phẫu thuật lấy thai", 5_500_000, 1.00, False),
    "H25.9": ("Phẫu thuật Phaco đặt thể thủy tinh nhân tạo", 7_500_000, 0.95, False),
    "N20.0": ("Tán sỏi thận ngoài cơ thể", 4_000_000, 0.70, False),
    "I21.9": ("Can thiệp mạch vành qua da, đặt stent", 45_000_000, 0.65, False),
    "I20.0": ("Chụp và can thiệp động mạch vành", 30_000_000, 0.35, False),
    "I63.9": ("Tiêu sợi huyết đường tĩnh mạch", 9_000_000, 0.20, False),
    "K92.2": ("Nội soi cầm máu đường tiêu hóa", 1_800_000, 0.80, False),
    "N17.9": ("Lọc máu cấp cứu", 4_500_000, 0.40, False),
    "A41.9": ("Lọc máu liên tục", 15_000_000, 0.25, False),
    "D56.9": ("Truyền khối hồng cầu", 1_200_000, 0.90, False),
    "C50.9": ("Truyền hóa chất (1 chu kỳ)", 2_000_000, 0.80, False),
    "C34.9": ("Truyền hóa chất (1 chu kỳ)", 2_000_000, 0.80, False),
    "C53.9": ("Truyền hóa chất (1 chu kỳ)", 2_000_000, 0.80, False),
    "C22.0": ("Nút mạch hóa chất (TACE)", 25_000_000, 0.40, False),
    "D25.9": ("Phẫu thuật nội soi bóc u xơ tử cung", 7_000_000, 0.70, False),
    "K01.1": ("Nhổ răng khôn mọc ngầm", 800_000, 0.90, True),
    "K02.9": ("Hàn răng (trám composite)", 250_000, 0.90, True),
    "K04.7": ("Điều trị tủy răng", 1_200_000, 0.80, True),
    "T14.1": ("Khâu vết thương phần mềm", 350_000, 0.90, True),
    "J32.9": ("Phẫu thuật nội soi mũi xoang", 6_000_000, 0.60, False),
}
# ---------------- XÁC SUẤT TÁI NHẬP VIỆN trong 30 ngày sau một đợt nội trú/cấp cứu (mặc định 0.05) ----------------
TAI_NHAP = {"I50.0": 0.25, "J44.1": 0.22, "J44.9": 0.15, "N18.9": 0.20, "K74.6": 0.25, "N17.9": 0.15,
            "A41.9": 0.15, "I21.9": 0.12, "I63.9": 0.10, "I61.9": 0.10, "K92.2": 0.12, "E11.9": 0.08,
            "J18.9": 0.10, "C50.9": 0.40, "C34.9": 0.40, "C53.9": 0.35, "C22.0": 0.30, "C18.9": 0.30,
            "C16.9": 0.30, "F20.9": 0.15, "D56.9": 0.30}

# --- Đối chiếu danh mục bệnh với bảng ICD-10 chính thức (Phụ lục ICD-10, bản tiếng Việt) ---
# Mọi mã trong DISEASES PHẢI có trong bảng tra cứu icd10_vi.csv (đặt cùng thư mục với script này; có thể đổi bằng
# biến môi trường ICD10_CSV). Dữ liệu sinh ra CHỈ chứa mã ICD-10 (không có cột tên bệnh); tên tiếng Việt do phần mềm dùng dữ liệu
# (UDF Hive icd_vn) tự tra từ mã. Tên trong DISEASES (lấy từ ten_vi) chỉ dùng cho phần mô tả danh mục trong README.
ICD10_CSV = os.environ.get("ICD10_CSV", os.path.join(os.path.dirname(os.path.abspath(__file__)), "icd10_vi.csv"))


def ap_ten_theo_icd10(path: str = ICD10_CSV) -> int:
    """Thay DISEASES[ma]['ten'] bằng tên tiếng Việt trong bảng ICD-10; báo lỗi nếu có mã không tồn tại."""
    with open(path, encoding="utf-8", newline="") as f:
        ten_vi = {r["ma_benh"]: r["ten_vi"] for r in csv.DictReader(f)}
    thieu = sorted(c for c in DISEASES if c not in ten_vi)
    if thieu:
        raise SystemExit(f"Mã không có trong bảng ICD-10 {path}: {thieu}")
    for c, d in DISEASES.items():
        d["ten"] = ten_vi[c]
    return len(DISEASES)


if os.path.exists(ICD10_CSV):
    ap_ten_theo_icd10()
else:
    print(f"CẢNH BÁO: không thấy {ICD10_CSV} - giữ tên bệnh rút gọn, mã ICD chưa được đối chiếu với bảng chính thức.",
          file=sys.stderr)

CHRONIC = [c for c, d in DISEASES.items() if d["man"]]
ACUTE = [c for c, d in DISEASES.items() if not d["man"]]
_missing = {t for d in DISEASES.values() for t in d["thuoc"] if t not in DRUGS} | \
           {t for d in DISEASES.values() for t in list(d["xn"]) + list(d["abn"]) if t not in LABS} | \
           {d["khoa"] for d in DISEASES.values() if d["khoa"] not in KHOA} | \
           {t for t in DRUGS if t not in GIA_THUOC} | {t for t in LABS if t not in GIA_XN} | \
           {c for c in list(THU_THUAT) + list(TAI_NHAP) if c not in DISEASES}
assert not _missing, f"Danh mục thiếu: {_missing}"

# Học vị bác sĩ phụ thuộc tuổi: (tuổi từ, {học vị: xác suất})
HOC_VI_THEO_TUOI = [
    (55, {"Bác sĩ": .10, "Bác sĩ CKI": .18, "Thạc sĩ, Bác sĩ": .12, "Bác sĩ CKII": .32, "Tiến sĩ, Bác sĩ": .16,
          "PGS.TS, Bác sĩ": .10, "GS.TS, Bác sĩ": .02}),
    (45, {"Bác sĩ": .12, "Bác sĩ CKI": .22, "Thạc sĩ, Bác sĩ": .18, "Bác sĩ CKII": .25, "Tiến sĩ, Bác sĩ": .16,
          "PGS.TS, Bác sĩ": .07}),
    (35, {"Bác sĩ": .20, "Bác sĩ CKI": .30, "Thạc sĩ, Bác sĩ": .28, "Bác sĩ CKII": .10, "Tiến sĩ, Bác sĩ": .12}),
    (30, {"Bác sĩ": .40, "Bác sĩ CKI": .28, "Thạc sĩ, Bác sĩ": .27, "Tiến sĩ, Bác sĩ": .05}),
    (28, {"Bác sĩ": .65, "Bác sĩ CKI": .15, "Thạc sĩ, Bác sĩ": .20}),
    (27, {"Bác sĩ": .85, "Thạc sĩ, Bác sĩ": .15}),            # ThS sớm nhất ~27 tuổi (bác sĩ nội trú)
    (0,  {"Bác sĩ": 1.0}),
]
HOC_VI_CAO = {"Bác sĩ CKII", "Tiến sĩ, Bác sĩ", "PGS.TS, Bác sĩ", "GS.TS, Bác sĩ"}   # được kéo dài tuổi công tác
# Tỉ lệ bác sĩ nữ theo khoa (giả định), các khoa khác 0.45
NU_THEO_KHOA = {"Sản phụ khoa": .70, "Nhi": .65, "Da liễu": .60, "Mắt": .55, "Răng Hàm Mặt": .55,
                "Nội tiết": .55, "Tai Mũi Họng": .50, "Ngoại tổng hợp": .18, "Ngoại tiết niệu": .15,
                "Chấn thương chỉnh hình": .12, "Hồi sức tích cực": .35}

# Tuổi bệnh nhân = tháp dân số VN (xấp xỉ, nhóm 5 tuổi 0-4 .. 85+) x hệ số sử dụng dịch vụ y tế theo tuổi
POP_5T = [7.4, 8.3, 7.9, 6.9, 6.8, 7.4, 8.0, 7.9, 7.4, 6.6, 6.0, 5.4, 4.6, 3.6, 2.4, 1.4, 1.0, 1.1]
HS_KHAM = [2.0, 0.9, 0.7, 0.6, 0.8, 0.9, 0.9, 0.9, 1.0, 1.2, 1.4, 1.7, 2.0, 2.3, 2.5, 2.6, 2.6, 2.4]
# Tỉ lệ nữ theo tuổi (nữ 20-44 cao do sản khoa; nữ cao tuổi nhiều hơn do sống thọ hơn)
NU_THEO_TUOI = [(0, .47), (15, .50), (20, .60), (45, .52), (65, .56), (80, .63)]
# Phân bố vùng của bệnh nhân/bác sĩ theo vị trí bệnh viện (--vung-bv)
VUNG_BV = {"toan_quoc": VUNG[1], "Bắc": [0.86, 0.10, 0.04], "Trung": [0.15, 0.75, 0.10], "Nam": [0.05, 0.12, 0.83]}


def sinh_tuoi_benh_nhan(rng, n):
    p = np.array(POP_5T) * np.array(HS_KHAM)
    grp = rng.choice(len(p), size=n, p=p / p.sum())
    tuoi = grp * 5 + rng.integers(0, 5, n)
    old = grp == len(p) - 1                                  # 85+: kéo dài tới ~100, giảm dần
    tuoi[old] = 85 + np.minimum(15, rng.exponential(4.5, old.sum()).astype(int))
    return tuoi


def sinh_ngay_dang_ky(rng, n, n_days, growth):
    """Ngày đăng ký, tính bằng số ngày so với đầu kỳ (số âm = đăng ký trước kỳ). Mật độ tăng growth mỗi năm.
    Bỏ 30 ngày ở hai đầu để mỗi bệnh nhân có ít nhất 30 ngày theo dõi nằm trong kỳ."""
    lo, hi = 30 - THEO_DOI, n_days - 30
    u = rng.random(n)
    k = np.log1p(growth) / 365.25
    x = np.log1p(u * np.expm1(k * (hi - lo))) / k if k else u * (hi - lo)
    return lo + x.astype(int)


def sinh_gioi_theo_tuoi(rng, tuoi):
    p_nu = np.select([tuoi >= a for a, _ in reversed(NU_THEO_TUOI)], [p for _, p in reversed(NU_THEO_TUOI)])
    return np.where(rng.random(len(tuoi)) < p_nu, "Nữ", "Nam")
NHOM_MAU = (["O", "B", "A", "AB"], [0.42, 0.30, 0.21, 0.07])
KQ_NOI_TRU = (["Khỏi", "Đỡ, giảm", "Không thay đổi", "Chuyển viện"], [0.55, 0.39, 0.03, 0.03])
FALLBACK_TINH = ["Hà Nội", "TP. Hồ Chí Minh", "Hải Phòng", "Đà Nẵng", "Cần Thơ", "Huế"]
FMT = "%Y-%m-%d %H:%M:%S"
THEO_DOI = 3 * 365                                           # số ngày mỗi bệnh nhân được theo dõi kể từ ngày đăng ký
# =============================================================================
# SCHEMA: (cột, kiểu Hive đề xuất, mô tả) - dùng chung cho header CSV và file README.md mô tả bộ dữ liệu
# =============================================================================
SCHEMA = {
    "bac_si": [
        ("ma_bac_si", "STRING", "Mã bác sĩ (khóa chính), dạng BSnnnnn"),
        ("ho_ten", "STRING", "Họ tên đầy đủ"),
        ("gioi_tinh", "STRING", "Nam / Nữ"),
        ("ngay_sinh", "DATE", "Ngày sinh (yyyy-MM-dd)"),
        ("chuyen_khoa", "STRING", "Khoa công tác (xem danh mục khoa)"),
        ("hoc_vi", "STRING", "Học vị/học hàm: Bác sĩ, Bác sĩ CKI, CKII, Thạc sĩ, Tiến sĩ, PGS.TS, GS.TS"),
        ("so_dien_thoai", "STRING", "Di động 10 số (giữ dạng STRING để không mất số 0 đầu)"),
        ("ngay_vao_lam", "DATE", "Ngày vào làm tại bệnh viện"),
    ],
    "benh_nhan": [
        ("ma_benh_nhan", "STRING", "Mã bệnh nhân (khóa chính), dạng BNnnnnnnn"),
        ("ho_ten", "STRING", "Họ tên đầy đủ"),
        ("gioi_tinh", "STRING", "Nam / Nữ (có thể NULL - lỗi cài sẵn)"),
        ("ngay_sinh", "DATE", "Ngày sinh (có thể NULL)"),
        ("dia_chi", "STRING", "Địa chỉ (có thể NULL)"),
        ("so_dien_thoai", "STRING", "Số liên hệ: di động 10 số / cố định 11 số; trẻ em là số người giám hộ; "
                                    "~2% ghi sai định dạng (+84, dấu chấm, số 11 chữ số cũ); có thể NULL"),
        ("ma_bhyt", "STRING", "Mã thẻ BHYT 15 ký tự (2 chữ đầu = đối tượng: TE, HS, HT, CN, DN, GD, HC); "
                              "rỗng = không có thẻ"),
        ("nhom_mau", "STRING", "O / A / B / AB (có thể NULL)"),
        ("benh_nen", "STRING", "Danh sách mã ICD-10 bệnh mạn tính, phân cách bằng ';' (rỗng = không có)"),
        ("ngay_dang_ky", "DATE", "Ngày đăng ký hồ sơ lần đầu"),
    ],
    "nhap_vien": [
        ("ma_luot_kham", "STRING", "Mã lượt khám/đợt điều trị (khóa chính), dạng LKnnnnnnnn"),
        ("ma_benh_nhan", "STRING", "-> benh_nhan.ma_benh_nhan"),
        ("ma_bac_si", "STRING", "-> bac_si.ma_bac_si (bác sĩ điều trị chính; có thể NULL)"),
        ("khoa", "STRING", "Khoa điều trị"),
        ("loai_kham", "STRING", "Ngoại trú / Nội trú / Cấp cứu"),
        ("thoi_gian_vao", "TIMESTAMP", "Thời điểm vào (yyyy-MM-dd HH:mm:ss) - CỘT PHÂN VÙNG năm/tháng"),
        ("thoi_gian_ra", "TIMESTAMP", "Thời điểm ra viện/kết thúc khám (có thể NULL)"),
        ("so_ngay_dieu_tri", "INT", "Số ngày nằm viện (0 với ngoại trú)"),
        ("ma_icd_chinh", "STRING", "Mã ICD-10 bệnh chính, GHI KHÔNG CHUẨN ~30% (I219, i21.9, ' I21.9 ', I21,9)"),
        ("ket_qua", "STRING", "Hoàn thành khám / Khỏi / Đỡ, giảm / Không thay đổi / Chuyển viện / Tử vong"),
        ("tien_kham", "BIGINT", "Tiền khám (VND), gồm phụ thu khám dịch vụ nếu có"),
        ("tien_giuong", "BIGINT", "Tiền giường = số ngày x giá giường của khoa"),
        ("ten_thu_thuat", "STRING", "Tên phẫu thuật/thủ thuật chính (rỗng nếu không có)"),
        ("tien_thu_thuat", "BIGINT", "Tiền phẫu thuật/thủ thuật"),
        ("tien_xet_nghiem", "BIGINT", "Tổng tiền xét nghiệm của lượt (= SUM xet_nghiem.don_gia)"),
        ("tien_thuoc", "BIGINT", "Tổng tiền thuốc của lượt (= SUM don_thuoc.thanh_tien)"),
        ("tong_chi_phi", "BIGINT", "Tổng chi phí = tiền khám + giường + thủ thuật + xét nghiệm + thuốc "
                                   "(một ít bản ghi bị cài sai: x20-80 hoặc âm)"),
        ("ty_le_bhyt", "DOUBLE", "Mức hưởng BHYT: 0 / 0.8 / 0.95 / 1.0"),
        ("bhyt_chi_tra", "BIGINT", "Quỹ BHYT chi trả = (tổng - phụ thu dịch vụ) x mức hưởng"),
        ("benh_nhan_chi_tra", "BIGINT", "Người bệnh cùng chi trả = tổng - BHYT"),
    ],
    "chan_doan_icd": [
        ("ma_luot_kham", "STRING", "-> nhap_vien.ma_luot_kham"),
        ("ma_benh_nhan", "STRING", "-> benh_nhan.ma_benh_nhan"),
        ("stt", "INT", "Thứ tự chẩn đoán trong lượt (1 = bệnh chính); khóa chính = (ma_luot_kham, stt)"),
        ("ma_icd", "STRING", "Mã ICD-10, GHI KHÔNG CHUẨN ~30%, ~0.3% mã rác (XYZ, I999, N/A...)"),
        ("loai_chan_doan", "STRING", "Bệnh chính / Bệnh kèm theo"),
        ("tinh_chat", "STRING", "Mạn tính / Cấp tính"),
        ("thoi_gian", "TIMESTAMP", "Thời điểm chẩn đoán (= thời gian vào) - CỘT PHÂN VÙNG"),
    ],
    "don_thuoc": [
        ("ma_dong_thuoc", "STRING", "Mã dòng thuốc (khóa chính)"),
        ("ma_luot_kham", "STRING", "-> nhap_vien.ma_luot_kham"),
        ("ma_benh_nhan", "STRING", "-> benh_nhan.ma_benh_nhan"),
        ("ma_bac_si", "STRING", "-> bac_si.ma_bac_si (bác sĩ kê đơn)"),
        ("ngay_ke", "TIMESTAMP", "Thời điểm kê đơn - CỘT PHÂN VÙNG"),
        ("ten_thuoc", "STRING", "Tên hoạt chất"),
        ("ham_luong", "STRING", "Hàm lượng"),
        ("duong_dung", "STRING", "Uống / Tiêm / Truyền / Bôi / Nhỏ / Hít..."),
        ("lieu_dung", "STRING", "Liều mỗi lần"),
        ("so_lan_ngay", "INT", "Số lần dùng mỗi ngày"),
        ("so_ngay", "INT", "Số ngày dùng"),
        ("so_luong", "INT", "Tổng số lượng cấp (một ít bản ghi <= 0 - lỗi cài sẵn)"),
        ("don_vi", "STRING", "Viên / Ống / Chai / Tuýp / Lọ..."),
        ("don_gia", "BIGINT", "Đơn giá (VND/đơn vị; có thể NULL)"),
        ("thanh_tien", "BIGINT", "= so_luong x don_gia (một ít bản ghi bị nhân 10 - lỗi cài sẵn)"),
    ],
    "xet_nghiem": [
        ("ma_xet_nghiem", "STRING", "Mã kết quả xét nghiệm (khóa chính)"),
        ("ma_luot_kham", "STRING", "-> nhap_vien.ma_luot_kham"),
        ("ma_benh_nhan", "STRING", "-> benh_nhan.ma_benh_nhan"),
        ("ma_bac_si_chi_dinh", "STRING", "-> bac_si.ma_bac_si"),
        ("thoi_gian_lay_mau", "TIMESTAMP", "Thời điểm lấy mẫu - CỘT PHÂN VÙNG"),
        ("ten_xet_nghiem", "STRING", "Tên xét nghiệm"),
        ("ket_qua", "STRING", "Giá trị (để STRING khi nạp thô, ép DOUBLE khi phân tích; có thể NULL, "
                              "một ít giá trị phi lý x100)"),
        ("don_vi", "STRING", "Đơn vị (có thể NULL)"),
        ("nguong_duoi", "DOUBLE", "Ngưỡng tham chiếu dưới"),
        ("nguong_tren", "DOUBLE", "Ngưỡng tham chiếu trên"),
        ("co_bat_thuong", "STRING", "H = cao, L = thấp, rỗng = bình thường"),
        ("don_gia", "BIGINT", "Giá xét nghiệm (VND)"),
    ],
    "thanh_toan": [
        ("ma_hoa_don", "STRING", "Số hóa đơn thanh toán ra viện (khóa chính), dạng HDnnnnnnnn"),
        ("ma_luot_kham", "STRING", "-> nhap_vien.ma_luot_kham (quan hệ 1-1; ~0.2% lượt khám bị thiếu hóa đơn)"),
        ("ma_benh_nhan", "STRING", "-> benh_nhan.ma_benh_nhan"),
        ("thoi_gian_thanh_toan", "TIMESTAMP", "Thời điểm quyết toán khi ra viện/kết thúc khám - CỘT PHÂN VÙNG"),
        ("loai_kham", "STRING", "Ngoại trú / Nội trú / Cấp cứu"),
        ("tong_chi_phi", "BIGINT", "Tổng chi phí ĐÚNG của lượt (đối chiếu với nhap_vien để phát hiện lỗi)"),
        ("bhyt_chi_tra", "BIGINT", "Phần quỹ BHYT chi trả (bệnh viện quyết toán với BHXH, người bệnh không trả)"),
        ("mien_giam", "BIGINT", "Số tiền được miễn giảm"),
        ("ly_do_mien_giam", "STRING", "Hộ nghèo / Hoàn cảnh khó khăn / Chính sách / rỗng"),
        ("benh_nhan_phai_tra", "BIGINT", "= tổng - BHYT - miễn giảm"),
        ("da_tam_ung", "BIGINT", "Tổng tiền đã tạm ứng trong đợt điều trị"),
        ("so_lan_tam_ung", "INT", "Số lần tạm ứng (0-2)"),
        ("thu_them", "BIGINT", "Phải thu thêm khi ra viện = max(0, phải trả - tạm ứng)"),
        ("hoan_tra", "BIGINT", "Hoàn lại tạm ứng thừa = max(0, tạm ứng - phải trả)"),
        ("da_thu", "BIGINT", "Số tiền thực thu tại thời điểm ra viện (= thu thêm - còn nợ)"),
        ("con_no", "BIGINT", "Số tiền còn nợ tại thời điểm ra viện"),
        ("hinh_thuc_thanh_toan", "STRING", "Tiền mặt / Chuyển khoản, QR / Thẻ ngân hàng / Ví điện tử / "
                                           "Không phát sinh (tiền mặt giảm dần, QR tăng dần 2020-2025)"),
        ("trang_thai", "STRING", "Đã thanh toán / Đã thu nợ / Còn nợ"),
        ("ngay_tat_toan", "TIMESTAMP", "Thời điểm thanh toán hết (rỗng nếu vẫn còn nợ đến cuối kỳ dữ liệu)"),
        ("thu_ngan", "STRING", "Mã nhân viên thu ngân"),
    ],
    "_loi_da_cai": [
        ("bang", "STRING", "Bảng chứa lỗi"),
        ("ma_ban_ghi", "STRING", "Mã bản ghi lỗi (với chan_doan_icd: ma_luot_kham#stt)"),
        ("loai_loi", "STRING", "Loại lỗi (xem mục Lỗi dữ liệu cài sẵn)"),
        ("mo_ta", "STRING", "Mô tả chi tiết, kèm giá trị đúng nếu có"),
    ],
}
HEADERS = {t: [c[0] for c in cols] for t, cols in SCHEMA.items()}
TABLE_INFO = {  # bảng: (mô tả, khóa chính, khóa ngoại, cột phân vùng năm/tháng đề xuất)
    "bac_si": ("Danh mục bác sĩ của bệnh viện", "ma_bac_si", "-", "không (bảng danh mục nhỏ)"),
    "benh_nhan": ("Thông tin hành chính, thẻ BHYT, bệnh nền của bệnh nhân", "ma_benh_nhan", "-", "ngay_dang_ky"),
    "nhap_vien": ("Mỗi dòng là một lượt khám ngoại trú hoặc một đợt điều trị nội trú/cấp cứu, kèm chi phí",
                  "ma_luot_kham", "ma_benh_nhan, ma_bac_si", "thoi_gian_vao"),
    "chan_doan_icd": ("Các chẩn đoán ICD-10 của từng lượt (bệnh chính + bệnh kèm theo)", "(ma_luot_kham, stt)",
                      "ma_luot_kham, ma_benh_nhan", "thoi_gian"),
    "don_thuoc": ("Từng dòng thuốc được kê trong lượt khám", "ma_dong_thuoc",
                  "ma_luot_kham, ma_benh_nhan, ma_bac_si", "ngay_ke"),
    "xet_nghiem": ("Từng kết quả xét nghiệm của lượt khám", "ma_xet_nghiem",
                   "ma_luot_kham, ma_benh_nhan, ma_bac_si_chi_dinh", "thoi_gian_lay_mau"),
    "thanh_toan": ("Hóa đơn thanh toán khi ra viện/kết thúc khám: tạm ứng, BHYT, miễn giảm, thu thêm/hoàn trả, "
                   "công nợ", "ma_hoa_don", "ma_luot_kham, ma_benh_nhan", "thoi_gian_thanh_toan"),
    "_loi_da_cai": ("\"Đáp án\" các lỗi dữ liệu đã cài - dùng để chấm kết quả kiểm tra chất lượng",
                    "-", "ma_ban_ghi -> bản ghi của bảng `bang`", "không"),
}
# Tỉ lệ lỗi cài sẵn (nhân với --dirty). Lỗi "null" không ghi vào _loi_da_cai vì đếm được trực tiếp.
DIRTY = dict(
    bn_sdt_khong_chuan=0.02,
    bn_sdt_null=0.03, bn_diachi_null=0.015, bn_nhommau_null=0.06, bn_ngaysinh_null=0.002, bn_gioi_null=0.001,
    nv_bacsi_null=0.003, nv_ra_null=0.004, nv_ra_truoc_vao=0.001, nv_chiphi_x=0.0015, nv_chiphi_am=0.0005,
    nv_icd_sai=0.002,
    tt_thieu=0.002, tt_khong_khop=0.001,
    cd_icd_sai=0.003,
    dt_gia_null=0.005, dt_soluong_sai=0.001, dt_thanhtien_sai=0.002,
    xn_kq_null=0.01, xn_phi_ly=0.001, xn_donvi_null=0.003,
)
ICD_RAC = ["", "XYZ", "I999", "123", "N/A", "??"]


def messy_icd(code: str, u: float) -> str:
    """Mô phỏng mã ICD nhập tay không chuẩn: thiếu dấu chấm, chữ thường, khoảng trắng, dấu phẩy."""
    if u < 0.70:
        return code
    if u < 0.80:
        return code.replace(".", "")
    if u < 0.88:
        return code.lower()
    if u < 0.93:
        return f" {code} "
    if u < 0.97:
        return code.replace(".", "").lower()
    return code.replace(".", ",") if "." in code else code + " "


def r100(x: float) -> int:
    """làm tròn tiền đến 100 đồng"""
    return int(round(x / 100.0)) * 100


# =============================================================================
# 4. MA TRẬN TRA CỨU NHANH (tính một lần)
# =============================================================================
def build_tables():
    A, C = len(ACUTE), len(CHRONIC)
    base = np.array([DISEASES[c]["w"] for c in ACUTE])
    age_mat = np.zeros((121, A))                       # hệ số theo tuổi (gồm cả giới hạn tuổi)
    for j, c in enumerate(ACUTE):
        d = DISEASES[c]
        lo, hi = d["tuoi"]
        for a in range(121):
            if not (lo <= a <= hi):
                continue
            f = 1.0
            if d["nhom"] == "tre":
                f = 2.0 if a < 16 else (0.5 if a >= 60 else 1.0)
            elif d["nhom"] == "gia":
                f = 3.0 if a >= 60 else (0.3 if a < 40 else 1.0)
            age_mat[a, j] = f
    season_mat = np.array([SEASONS[DISEASES[c]["mua"]] for c in ACUTE]).T          # (12, A)
    sex_mask = {g: np.array([DISEASES[c]["gioi"] in (None, g) for c in ACUTE], float) for g in ("Nam", "Nữ")}
    risk = np.zeros((A, C))                                                         # bệnh nền làm tăng nguy cơ
    cidx = {c: i for i, c in enumerate(CHRONIC)}
    for j, c in enumerate(ACUTE):
        for r in DISEASES[c]["nguy_co"]:
            if r in cidx:
                risk[j, cidx[r]] = 1.0
    risk_boost = {c: 1.0 for c in ACUTE}
    for c in ("J44.1",):                                # đợt cấp chỉ xảy ra ở người có bệnh nền tương ứng
        risk_boost[c] = 0.0
    no_risk_factor = np.array([risk_boost[c] for c in ACUTE])
    return dict(base=base, age=age_mat, season=season_mat, sex=sex_mask, risk=risk, cidx=cidx,
                no_rf=no_risk_factor, has_rf=risk.sum(1) > 0)


def doctor_roster(n_doctors, seed, id_offset=0):
    """Phân bổ số bác sĩ theo khoa (tất định theo seed) -> {khoa: [ma_bac_si,...]}; mã bác sĩ cộng thêm id_offset."""
    rng = np.random.default_rng(seed)
    load = {k: 0.0 for k in KHOA}
    for d in DISEASES.values():
        load[d["khoa"]] += d["w"] + d["prev"] * 40
    load["Nhi"] += 15
    share = np.array([load[k] for k in KHOA]) * rng.uniform(0.8, 1.2, len(KHOA))
    alloc = np.maximum(3, np.round(share / share.sum() * n_doctors).astype(int))
    while alloc.sum() > n_doctors:
        alloc[np.argmax(alloc)] -= 1
    while alloc.sum() < n_doctors:
        alloc[np.argmin(alloc)] += 1
    roster, idx = {}, 0
    for k, n in zip(KHOA, alloc):
        roster[k] = [f"BS{id_offset + idx + i + 1:05d}" for i in range(n)]
        idx += n
    return roster


def chon_hinh_thuc(rng, t, tuoi, start, end):
    x = min(1.0, max(0.0, (t.date() - start).days / max(1, (end - start).days)))
    keys = list(HINH_THUC_TT)
    w = np.array([a + (b - a) * x for a, b in HINH_THUC_TT.values()])
    if tuoi >= 65:
        w[0] += 0.15                                          # người cao tuổi dùng tiền mặt nhiều hơn
    return keys[int(rng.choice(len(keys), p=w / w.sum()))]


def open_csv(path, gz):
    """Mở file CSV để ghi. File đang ghi có đuôi .tmp (và tên bắt đầu bằng dấu chấm) nên các công cụ đọc thư mục bỏ qua nó."""
    f = gzip.open(path + ".gz.tmp", "wt", encoding="utf-8", newline="", compresslevel=5) if gz else \
        open(path + ".tmp", "w", encoding="utf-8", newline="")
    return f, csv.writer(f)


def ten_tam(shard, phan, gz):
    """Tên file tạm khi đang sinh: .part-<TT><PPP>_thread<TT>.csv[.gz].tmp - có nhãn thread nên các thread không ghi đè nhau."""
    return f".part-{shard:02d}{phan:03d}_thread{shard:02d}.csv" + (".gz" if gz else "") + ".tmp"


def ts_mac_dinh(end):
    """Timestamp GIẢ LẬP mặc định cho lượt sinh: 00:00:00 của ngày sau ngày cuối của dữ liệu (--end), nên luôn sau ca nhập viện cuối cùng
    (mọi lượt khám được sinh trong khoảng --start..--end) và lượt sinh cho giai đoạn sau sẽ có timestamp lớn hơn. Không phải giờ thực."""
    return (date.fromisoformat(end) + timedelta(days=1)).strftime("%Y%m%d") + "000000"


def hoan_tat_ten_file(out, ts):
    """Sau khi mọi thread đã sinh xong: đổi tên .part-TTPPP_threadTT.csv[.gz].tmp thành part-<ts>_TTPPP.csv[.gz].
    ts (yyyymmddHHMMSS) chỉ là nhãn thời điểm sinh để bổ sung phần mới vào HDFS và xóa phần cũ, không liên quan tới ngày trong dữ liệu.
    Nếu tên đích đã có (cùng timestamp) thì tăng ts thêm 1 giây cho đến khi không trùng, nên không bao giờ ghi đè phần cũ."""
    tam = [(d, f) for d in sorted(glob.glob(os.path.join(out, "*"))) if os.path.isdir(d)
           for f in sorted(os.listdir(d)) if f.startswith(".part-") and f.endswith(".tmp")]
    dich = lambda f, ts: f"part-{ts}_{f[len('.part-'):f.index('_thread')]}{f[f.index('.csv'):-4]}"   # part-<ts>_TTPPP.csv[.gz]
    while any(os.path.exists(os.path.join(d, dich(f, ts))) for d, f in tam):
        ts = (datetime.strptime(ts, "%Y%m%d%H%M%S") + timedelta(seconds=1)).strftime("%Y%m%d%H%M%S")
    for d, f in tam:
        os.replace(os.path.join(d, f), os.path.join(d, dich(f, ts)))
    return ts


class RotatingCsv:
    """Ghi CSV vào thư mục `thu_muc`; khi file đạt gần `gioi_han` byte (trên đĩa, sau nén nếu có) thì mở file kế tiếp.
    Tên file tạm: .part-<2 chữ số thread><3 chữ số phần>_thread<TT>.csv[.gz].tmp, ví dụ .part-03001_thread03.csv.gz.tmp (thread 3, phần 1);
    hoan_tat_ten_file() đổi thành part-<timestamp>_03001.csv.gz khi tất cả thread đã xong.
    Mỗi file đều có dòng tiêu đề. gioi_han = 0: không cắt (mỗi thread một file)."""
    LO = 2000            # số dòng ghi mỗi lần trước khi kiểm tra dung lượng
    DU = 4 << 20         # chừa 4 MB để một lần ghi cuối không làm file vượt giới hạn

    def __init__(self, thu_muc, shard, header, gz, gioi_han):
        self.thu_muc, self.shard, self.header, self.gz, self.gioi_han = thu_muc, shard, header, gz, gioi_han
        self.phan, self.da_day, self.f = 0, False, None
        self._mo()

    def _mo(self):
        path = os.path.join(self.thu_muc, ten_tam(self.shard, self.phan, self.gz))
        if self.gz:      # ghi gzip vào file thô để biết dung lượng nén thực tế bằng raw.tell()
            self.raw = open(path, "wb")
            self.f = io.TextIOWrapper(gzip.GzipFile(fileobj=self.raw, mode="wb", compresslevel=5), encoding="utf-8", newline="")
        else:
            self.raw = None
            self.f = open(path, "w", encoding="utf-8", newline="")
        self.w = csv.writer(self.f)
        self.w.writerow(self.header)
        self.da_day = False

    def _dong(self):
        self.f.close()
        if self.raw:
            self.raw.close()

    def writerow(self, row):
        self.writerows([row])

    def writerows(self, rows):
        for i in range(0, len(rows), self.LO):
            if self.da_day:                      # file trước đã đầy -> sang phần mới (chỉ mở khi còn dữ liệu để ghi)
                self._dong(); self.phan += 1; self._mo()
            self.w.writerows(rows[i:i + self.LO])
            if self.gioi_han:
                size = (self.raw if self.raw else self.f.buffer).tell()
                self.da_day = size >= self.gioi_han - self.DU

    def close(self):
        self._dong()


def make_faker(locale, seed):
    """Faker chỉ còn dùng để sinh ĐỊA CHỈ; không cài Faker vẫn chạy (địa chỉ rút gọn)."""
    try:
        from faker import Faker
    except ImportError:
        return None
    fk = Faker(locale)
    fk.seed_instance(seed)
    return fk


def fk_address(fk, rng):
    tinh = FALLBACK_TINH[int(rng.integers(0, len(FALLBACK_TINH)))]
    if fk is None:
        return f"Số {rng.integers(1, 300)}, {tinh}"
    try:
        return fk.address().replace("\n", ", ")
    except AttributeError:
        return f"{fk.street_address()}, {tinh}"


# =============================================================================
# 5. SINH BẢNG BÁC SĨ (tiến trình chính)
# =============================================================================
def write_doctors(a, roster):
    rng = np.random.default_rng(a.seed + 7)
    start, end = date.fromisoformat(a.start), date.fromisoformat(a.end)
    so_nam = (end - start).days / 365.25                      # độ dài kỳ dữ liệu
    p_vung = VUNG_BV[a.vung_bv]
    f, w = open_csv(os.path.join(a.out, "bac_si", ".part-00000_thread00.csv"), a.gzip)
    w.writerow(HEADERS["bac_si"])
    i = 0
    for khoa in KHOA:
        for ma in roster[khoa]:
            gioi = "Nữ" if rng.random() < NU_THEO_KHOA.get(khoa, 0.45) else "Nam"
            # tuổi tại đầu kỳ: tốt nghiệp ~24 tuổi; bác sĩ trẻ đông hơn (phân bố mũ cắt cụt)
            while True:
                tuoi = 24 + int(rng.exponential(17))
                hv_p = next(p for t, p in HOC_VI_THEO_TUOI if tuoi >= t)
                hoc_vi = list(hv_p)[int(rng.choice(len(hv_p), p=list(hv_p.values())))]
                # còn công tác tới cuối kỳ: nam <= 61, nữ <= 58 (học vị cao được kéo dài thêm)
                tran = (61 if gioi == "Nam" else 58) + (4 if hoc_vi in HOC_VI_CAO else 0)
                if tuoi + so_nam <= tran:
                    break
            ns = start - timedelta(days=int(tuoi * 365.25 + rng.integers(0, 365)))
            tot_nghiep = ns + timedelta(days=int((24 + rng.random() * 1.5) * 365.25))
            vao_lam = tot_nghiep + timedelta(days=int(rng.random() * max(30, (start - tot_nghiep).days)))
            vao_lam = min(vao_lam, start - timedelta(days=int(rng.integers(1, 60))))
            vung = VUNG[0][int(rng.choice(3, p=p_vung))]
            w.writerow([ma, sinh_ho_ten(rng, gioi, ns.year, vung), gioi, ns.isoformat(), khoa, hoc_vi,
                        sinh_sdt(rng, a.id_offset + 9_000_000 + i, tuoi + 3, vung), vao_lam.isoformat()])
            i += 1
    f.close()


# =============================================================================
# 6. SINH MỘT PHẦN (shard): bệnh nhân [p0, p1) và toàn bộ lượt khám của họ
# =============================================================================
def run_shard(shard, p0, p1, n_visits, vid0, a, roster):
    rng = np.random.default_rng([a.seed, shard])
    fk = make_faker(a.locale, a.seed * 1000 + shard)
    T = build_tables()
    D = a.dirty
    P = {k: v * D for k, v in DIRTY.items()}
    start, end = date.fromisoformat(a.start), date.fromisoformat(a.end)
    n_days = (end - start).days
    n = p1 - p0
    gioi_han = int(a.max_file_mb * 1024 * 1024)            # byte; 0 = không cắt file
    W = files = {k: RotatingCsv(os.path.join(a.out, k), shard, HEADERS[k], a.gzip, gioi_han)
                 for k in ("benh_nhan", "nhap_vien", "chan_doan_icd", "don_thuoc", "xet_nghiem", "thanh_toan",
                           "_loi_da_cai")}
    cnt = {k: 0 for k in files}
    loi = []                                                  # các lỗi đã cài: (bảng, mã, loại, mô tả)

    # ---------- bệnh nhân ----------
    ages = sinh_tuoi_benh_nhan(rng, n)
    reg_off = sinh_ngay_dang_ky(rng, n, n_days, a.growth)
    qs_dau = np.maximum(reg_off, 0)                           # phần theo dõi nằm trong kỳ dữ liệu: [qs_dau, qs_cuoi]
    qs_cuoi = np.minimum(reg_off + THEO_DOI, n_days)
    gioi_arr = sinh_gioi_theo_tuoi(rng, ages)
    vung_arr = rng.choice(3, size=n, p=VUNG_BV[a.vung_bv])
    sdt_nguoi_lon = []                                        # (năm sinh, số) để trẻ em dùng số của người giám hộ
    mau = rng.choice(NHOM_MAU[0], size=n, p=NHOM_MAU[1])
    births, regs, chronics, tyle = [], [], [], []
    rows = []
    for i in range(n):
        reg = start + timedelta(days=int(reg_off[i]))
        birth = reg - timedelta(days=int(ages[i] * 365.25 + rng.integers(0, 365)))
        age_mid = ages[i] + ((qs_dau[i] + qs_cuoi[i]) / 2 - reg_off[i]) / 365.25      # tuổi giữa giai đoạn theo dõi
        g = gioi_arr[i]
        chronic = []
        for c in CHRONIC:
            d = DISEASES[c]
            if d["gioi"] not in (None, g) or not (d["tuoi"][0] <= age_mid <= d["tuoi"][1]):
                continue
            f = float(np.clip((age_mid - 20) / 40, 0.05, 1.5)) if d["age"] else 1.0
            if rng.random() < d["prev"] * f:
                chronic.append(c)
        # thẻ BHYT: ~7% không có thẻ (tự chi trả 100%)
        if rng.random() < 0.07:
            bhyt, ty = "", 0.0
        else:
            pre = "TE" if ages[i] < 6 else "HS" if ages[i] < 18 else "HT" if ages[i] >= 60 else \
                ("DN", "GD", "HC", "CN")[int(rng.choice(4, p=[0.45, 0.3, 0.15, 0.1]))]
            bhyt = f"{pre}{rng.integers(1, 5)}{rng.integers(1, 100):02d}{rng.integers(0, 10**10):010d}"
            ty = TY_LE_BHYT[pre]
        u = rng.random(7)
        vung = VUNG[0][vung_arr[i]]
        ma_bn = f"BN{a.id_offset + p0 + i + 1:07d}"
        # số điện thoại: trẻ < 15 tuổi khai số người giám hộ (40% trùng số một người lớn khác trong dữ liệu
        # - mô phỏng cùng gia đình); người >= 75 tuổi hay khai số con cháu; người >= 60 có ít số cố định
        if ages[i] < 15:
            cand = [s_ for y, s_ in sdt_nguoi_lon[-300:] if 20 <= birth.year - y <= 45]
            if cand and u[5] < 0.4:
                sdt = cand[int(rng.integers(0, len(cand)))]
            else:
                sdt = sinh_sdt(rng, a.id_offset + p0 + i, int(ages[i]) + 30, vung)
        else:
            tuoi_dung = int(ages[i]) - 30 if (ages[i] >= 75 and u[6] < 0.35) else int(ages[i])
            sdt = sinh_sdt(rng, a.id_offset + p0 + i, tuoi_dung, vung, p_co_dinh=0.06 if ages[i] >= 60 else 0.01)
            if 20 <= ages[i] <= 60:
                sdt_nguoi_lon.append((birth.year, sdt))
        if u[3] < P["bn_sdt_null"]:
            sdt = ""
        elif rng.random() < P["bn_sdt_khong_chuan"]:
            sdt_x, mt = lam_ban_sdt(rng, sdt)
            loi.append(("benh_nhan", ma_bn, "sdt_khong_chuan", f"{sdt} ghi thành '{sdt_x}' ({mt})"))
            sdt = sdt_x
        rows.append([ma_bn, sinh_ho_ten(rng, g, birth.year, vung),
                     "" if u[0] < P["bn_gioi_null"] else g,
                     "" if u[1] < P["bn_ngaysinh_null"] else birth.isoformat(),
                     "" if u[2] < P["bn_diachi_null"] else fk_address(fk, rng),
                     sdt,
                     bhyt, "" if u[4] < P["bn_nhommau_null"] else mau[i], ";".join(chronic), reg.isoformat()])
        births.append(birth), regs.append(reg), chronics.append(chronic), tyle.append(ty)
    W["benh_nhan"].writerows(rows)
    cnt["benh_nhan"] = n

    # ---------- số lượt khám mỗi bệnh nhân ----------
    # số lượt tỉ lệ với thời gian theo dõi trong kỳ; người đăng ký trước kỳ trừ bớt phần bù cho 1 lượt tối thiểu,
    # nếu không các tháng đầu kỳ sẽ đông bất thường
    thoi_gian = qs_cuoi - qs_dau - np.where(reg_off < 0, THEO_DOI * n / n_visits, 0)
    weight = rng.gamma(1.2, 1.0, n) * (1 + 0.5 * np.array([len(c) for c in chronics])) * np.maximum(thoi_gian, 1)
    counts = rng.multinomial(n_visits - n, weight / weight.sum()) + 1

    buf = {k: [] for k in ("nhap_vien", "chan_doan_icd", "don_thuoc", "xet_nghiem", "thanh_toan")}
    dem_loi = Counter()

    def flush():
        for k, r in buf.items():
            W[k].writerows(r)
            cnt[k] += len(r)
            r.clear()
        W["_loi_da_cai"].writerows(loi)
        cnt["_loi_da_cai"] += len(loi)
        dem_loi.update(r[2] for r in loi)
        loi.clear()

    vid, n_dt, n_xn = vid0, a.id_offset * 100, a.id_offset * 100     # bộ đếm mã đơn thuốc/xét nghiệm cũng dịch theo id_offset
    for i in range(n):
        ma_bn = f"BN{a.id_offset + p0 + i + 1:07d}"
        birth, reg, chronic, g, ty = births[i], regs[i], chronics[i], gioi_arr[i], tyle[i]
        cvec = np.zeros(len(CHRONIC))
        for c in chronic:
            cvec[T["cidx"][c]] = 1
        rf = T["risk"] @ cvec
        pvec = T["base"] * T["sex"][g] * np.where(T["has_rf"], T["no_rf"] + 1.5 * rf, 1.0)
        k_vis = int(counts[i])
        ngay_kham = rng.integers(qs_dau[i], qs_cuoi[i] + 1, k_vis)
        if reg_off[i] >= 0:
            ngay_kham[0] = reg_off[i]                              # đăng ký trong kỳ: lượt đầu tiên là ngày đăng ký
        dates = [start + timedelta(days=int(o)) for o in np.sort(ngay_kham)]
        u = rng.random((k_vis, 14))
        dirty_u = rng.random((k_vis, 7))                  # cột cuối không dùng, giữ để chuỗi ngẫu nhiên không đổi
        prev_ra, prev_nt, force = None, False, None                         # force = (ngày tái nhập, mã bệnh) nếu có
        for j in range(k_vis):
            ur = u[j]
            vid += 1
            ma_lk = f"LK{a.id_offset + vid:08d}"
            d_vao = dates[j]
            if force is not None:
                d_vao = force[0]
            # không cho lượt khám mới bắt đầu trước khi lượt trước kết thúc
            if prev_ra is not None and (d_vao < prev_ra.date() or (prev_nt and d_vao <= prev_ra.date())):
                d_vao = prev_ra.date() + timedelta(days=(1 + int(ur[13] * 20)) if prev_nt else int(ur[13] * 3))
            if d_vao > end:
                d_vao = end
            age = min(120, d_vao.year - birth.year - ((d_vao.month, d_vao.day) < (birth.month, birth.day)))

            # --- bệnh chính ---
            if force is not None and ur[12] < 0.7:
                prim = force[1]
            elif chronic and ur[0] < 0.5:
                prim = chronic[int(ur[1] * len(chronic))]
            else:
                wv = pvec * T["age"][age] * T["season"][d_vao.month - 1]
                cs = np.cumsum(wv)
                prim = ACUTE[int(np.searchsorted(cs, ur[1] * cs[-1], side="right"))] if cs[-1] > 0 else "Z00.0"
            dz = DISEASES[prim]
            khoa = "Nhi" if (age < 16 and dz["khoa"] in TO_NHI) else dz["khoa"]
            bs = roster[khoa]
            ma_bs = bs[int(ur[2] * len(bs))]

            # --- loại khám & thời gian ---
            if force is not None:
                loai = "Cấp cứu" if ur[3] < 0.35 else "Nội trú"
            elif dz["cap_cuu"] and ur[3] < 0.85:
                loai = "Cấp cứu"
            elif ur[3] < dz["noi_tru"]:
                loai = "Nội trú"
            else:
                loai = "Ngoại trú"
            force = None
            mins = int(ur[4] * 1440) if loai == "Cấp cứu" else 420 + int(ur[4] * 570)
            t_vao = datetime(d_vao.year, d_vao.month, d_vao.day) + timedelta(minutes=mins)
            if prev_ra is not None and t_vao <= prev_ra:      # cùng ngày / dồn cuối kỳ: lùi sau lượt trước
                t_vao = prev_ra + timedelta(minutes=30 + int(ur[4] * 120))
                d_vao = t_vao.date()
                if d_vao > end:                               # hết kỳ dữ liệu → bỏ các lượt còn lại
                    break
            if loai == "Ngoại trú":
                los = 0
                t_ra = t_vao + timedelta(minutes=20 + int(ur[5] * 160))
                ket_qua = "Hoàn thành khám"
            else:
                los = max(1, int(round(rng.gamma(4.0, max(dz["los"], 1) / 4.0))))
                t_ra = datetime(d_vao.year, d_vao.month, d_vao.day) + timedelta(days=los, hours=8 + int(ur[5] * 9))
                p_die = dz["tu_vong"] * (1.5 if age >= 75 else 1.0)
                if j == k_vis - 1 and ur[6] < p_die:
                    ket_qua = "Tử vong"
                else:
                    ket_qua = KQ_NOI_TRU[0][int(np.searchsorted(np.cumsum(KQ_NOI_TRU[1]), ur[7], side="right"))]
            if t_ra.date() > end:
                t_ra = datetime(end.year, end.month, end.day, 23, 0)
                los = max(0, (t_ra.date() - d_vao).days)
            if t_ra <= t_vao:
                t_ra = t_vao + timedelta(minutes=20 + int(ur[5] * 160))
            prev_ra, prev_nt = t_ra, loai != "Ngoại trú"
            # lên lịch tái nhập viện trong 30 ngày (chỉ khi còn lượt khám sau và không tử vong)
            if loai != "Ngoại trú" and ket_qua not in ("Tử vong", "Chuyển viện") and j < k_vis - 1:
                p_re = TAI_NHAP.get(prim, 0.05) * (1.3 if age >= 70 else 1.0)
                if ur[10] < p_re:
                    re_prim = prim if (ur[11] < 0.7 or not chronic) else chronic[int(ur[11] * len(chronic)) % len(chronic)]
                    ngay_lai = t_ra.date() + timedelta(days=1 + int(ur[9] * 29))
                    if ngay_lai <= end:                       # rơi ra ngoài kỳ thì thôi, không dồn vào ngày cuối
                        force = (ngay_lai, re_prim)
            s_vao, s_ra = t_vao.strftime(FMT), t_ra.strftime(FMT)

            # --- chẩn đoán (mã ICD ghi không chuẩn) ---
            dx = [prim] + [c for c in chronic if c != prim and rng.random() < 0.6][:4]
            icd_raw = [messy_icd(c, rng.random()) for c in dx]
            for k, c in enumerate(dx, start=1):
                ma = icd_raw[k - 1]
                if rng.random() < P["cd_icd_sai"]:
                    ma = ICD_RAC[int(rng.integers(0, len(ICD_RAC)))]
                    loi.append(["chan_doan_icd", f"{ma_lk}#{k}", "ma_icd_khong_hop_le", f"'{ma}' (đúng: {c})"])
                buf["chan_doan_icd"].append([ma_lk, ma_bn, k, ma,
                                             "Bệnh chính" if k == 1 else "Bệnh kèm theo",
                                             "Mạn tính" if DISEASES[c]["man"] else "Cấp tính", s_vao])

            # --- đơn thuốc ---
            used, tien_thuoc = set(), 0
            ngay = d_vao.isoformat()
            for k, c in enumerate(dx):
                opts = DISEASES[c]["thuoc"]
                if not opts or (k > 0 and rng.random() > 0.8):
                    continue
                m = 2 if (len(opts) >= 2 and rng.random() < 0.4) else 1
                for ten in rng.choice(opts, size=m, replace=False):
                    ten = str(ten)
                    if ten in used:
                        continue
                    used.add(ten)
                    hl, duong, lieu, lan, dv, mot = DRUGS[ten]
                    if loai != "Ngoại trú":
                        so_ngay = max(1, los)
                    elif DISEASES[c]["man"]:
                        so_ngay = 30
                    else:
                        so_ngay = (3, 5, 7)[int(rng.integers(0, 3))]
                    so_luong = 1 if mot else so_ngay * lan
                    don_gia = GIA_THUOC[ten]
                    thanh_tien = so_luong * don_gia
                    tien_thuoc += thanh_tien
                    n_dt += 1
                    ma_dt = f"DT{shard:03d}{n_dt:09d}"
                    du = rng.random(3)
                    if du[0] < P["dt_gia_null"]:
                        don_gia_s, thanh_tien_s = "", ""
                    else:
                        don_gia_s, thanh_tien_s = don_gia, thanh_tien
                        if du[1] < P["dt_soluong_sai"]:
                            so_luong = (0, -so_luong)[int(du[2] * 2)]
                            loi.append(["don_thuoc", ma_dt, "so_luong_khong_hop_le", f"so_luong = {so_luong}"])
                        elif du[2] < P["dt_thanhtien_sai"]:
                            thanh_tien_s = thanh_tien * 10
                            loi.append(["don_thuoc", ma_dt, "thanh_tien_sai", "thanh_tien = 10 x so_luong x don_gia"])
                    buf["don_thuoc"].append([ma_dt, ma_lk, ma_bn, ma_bs, ngay, ten, hl, duong, lieu, lan, so_ngay,
                                             so_luong, dv, don_gia_s, thanh_tien_s])

            # --- xét nghiệm ---
            tests = list(dz["xn"])
            for c in dx[1:]:
                if rng.random() < 0.3:
                    tests += DISEASES[c]["xn"]
            if loai != "Ngoại trú":
                tests += INPATIENT_BASIC
            tests = list(dict.fromkeys(tests))
            tien_xn = 0
            if tests:
                specs = [DISEASES[c]["abn"] for c in dx]
                rounds = [(t_vao + timedelta(minutes=30 + int(ur[8] * 90)), 1.0)]
                if loai != "Ngoại trú" and los >= 3:
                    rounds.append((t_ra - timedelta(hours=4 + int(ur[9] * 20)), 0.4))
                z = rng.standard_normal((len(rounds), len(tests), 2))
                xu = rng.random((len(rounds), len(tests), 3))
                for r, (t_lay, shrink) in enumerate(rounds):
                    s_lay = t_lay.strftime(FMT)
                    for q, test in enumerate(tests):
                        unit, lo, hi, dec = LABS[test]
                        normal = (lo + hi) / 2 + z[r, q, 0] * (hi - lo) / 6
                        spec = next((s[test] for s in specs if test in s), None)
                        if spec is None:
                            v = normal
                        else:
                            v = 10 ** (spec[1] + z[r, q, 1] * spec[2]) if spec[0] == L else spec[0] + z[r, q, 1] * spec[1]
                            v = normal + (v - normal) * shrink
                        v = max(v, 0.0 if lo == 0 else lo * 0.3)
                        v = round(float(v), dec) if dec else int(round(v))
                        flag = "H" if v > hi else ("L" if v < lo else "")
                        gia = GIA_XN[test]
                        tien_xn += gia
                        n_xn += 1
                        ma_xn = f"XN{shard:03d}{n_xn:010d}"
                        if xu[r, q, 0] < P["xn_kq_null"]:
                            v, flag = "", ""
                        elif xu[r, q, 1] < P["xn_phi_ly"]:
                            v = round(float(v) * 100, dec) if dec else int(v) * 100
                            flag = "H"
                            loi.append(["xet_nghiem", ma_xn, "gia_tri_phi_ly", f"{test} = {v} {unit} (x100)"])
                        if xu[r, q, 2] < P["xn_donvi_null"]:
                            unit = ""
                        buf["xet_nghiem"].append([ma_xn, ma_lk, ma_bn, ma_bs, s_lay, test, v, unit, lo, hi, flag, gia])

            # --- chi phí lượt khám ---
            tien_kham = PHI_KHAM[loai]
            dich_vu = PHI_KHAM_DICH_VU if (loai == "Ngoại trú" and ur[12] < 0.10) else 0
            tien_kham += dich_vu
            tien_giuong = 0 if loai == "Ngoại trú" else los * GIA_GIUONG.get(khoa, GIA_GIUONG_MAC_DINH)
            ten_tt, tien_tt = "", 0
            tt = THU_THUAT.get(prim)
            if tt and (loai != "Ngoại trú" or tt[3]) and ur[13] < tt[2]:
                ten_tt, tien_tt = tt[0], r100(tt[1] * (0.9 + 0.3 * ur[11]))
            tong = tien_kham + tien_giuong + tien_tt + tien_xn + tien_thuoc
            bhyt_tra = r100((tong - dich_vu) * ty)
            bn_tra = tong - bhyt_tra
            row = [ma_lk, ma_bn, ma_bs, khoa, loai, s_vao, s_ra, los, icd_raw[0], ket_qua, tien_kham, tien_giuong,
                   ten_tt, tien_tt, tien_xn, tien_thuoc, tong, ty, bhyt_tra, bn_tra]

            # --- hóa đơn thanh toán ra viện (tính trên chi phí ĐÚNG, trước khi cài lỗi vào nhap_vien) ---
            tu = rng.random(12)
            if tu[0] < P["tt_thieu"]:
                loi.append(["thanh_toan", ma_lk, "thieu_hoa_don", "lượt khám không có hóa đơn thanh toán"])
            else:
                noi_tru = loai != "Ngoại trú"
                mien, ly_do = 0, ""
                if noi_tru and bn_tra > 0 and tu[1] < 0.012:
                    ly_do = ("Hộ nghèo", "Hoàn cảnh khó khăn", "Chính sách")[int(tu[2] * 3)]
                    mien = bn_tra if ly_do == "Hộ nghèo" else r100(bn_tra * (0.3 + 0.5 * tu[3]))
                phai_tra = bn_tra - mien
                # tạm ứng khi nhập viện (bội số 500.000đ); đợt dài ngày có thể tạm ứng lần 2
                tam_ung, n_tu = 0, 0
                if noi_tru and bn_tra > 0 and (loai == "Nội trú" or tu[4] < 0.6):
                    muc = max(1_000_000 if loai == "Nội trú" else 500_000, bn_tra * (0.5 + tu[5]))
                    tam_ung, n_tu = int(np.ceil(muc / 500_000)) * 500_000, 1
                    if los > 10 and tu[6] < 0.5:
                        tam_ung += int(np.ceil(bn_tra * 0.3 / 500_000)) * 500_000
                        n_tu = 2
                thu_them, hoan = max(0, phai_tra - tam_ung), max(0, tam_ung - phai_tra)
                # công nợ: chủ yếu ca nội trú chi phí lớn, không có BHYT
                con_no = 0
                p_no = 0.0 if not noi_tru else (0.10 if (ty == 0 and thu_them > 20_000_000) else 0.015)
                if thu_them > 0 and tu[7] < p_no:
                    con_no = r100(thu_them * (0.3 + 0.7 * tu[8]))
                if noi_tru:
                    t_tt = t_ra + (timedelta(hours=2 + int(tu[9] * 60)) if ket_qua == "Tử vong"
                                   else timedelta(minutes=-90 + int(tu[9] * 120)))
                else:
                    t_tt = t_ra + timedelta(minutes=5 + int(tu[9] * 60))
                t_tt = max(t_tt, t_vao + timedelta(minutes=10))
                if t_tt.date() > end:
                    t_tt = datetime(end.year, end.month, end.day, 23, 59)
                trang_thai, tat_toan = "Đã thanh toán", t_tt
                if con_no:
                    tat_toan = t_tt + timedelta(days=5 + int(tu[10] * 120))
                    if tu[11] < 0.3 or tat_toan.date() > end:
                        trang_thai, tat_toan = "Còn nợ", None
                    else:
                        trang_thai = "Đã thu nợ"
                hinh_thuc = "Không phát sinh" if (thu_them == 0 and tam_ung == 0) else \
                    chon_hinh_thuc(rng, t_tt, age, start, end)
                da_thu = thu_them - con_no
                if rng.random() < P["tt_khong_khop"]:
                    lech = r100(rng.uniform(100_000, 2_000_000)) * (1 if rng.random() < 0.5 else -1)
                    loi.append(["thanh_toan", f"HD{a.id_offset + vid:08d}", "thanh_toan_khong_khop",
                                f"da_thu {da_thu} ghi thành {da_thu + lech}"])
                    da_thu += lech
                buf["thanh_toan"].append([
                    f"HD{a.id_offset + vid:08d}", ma_lk, ma_bn, t_tt.strftime(FMT), loai, tong, bhyt_tra, mien, ly_do, phai_tra,
                    tam_ung, n_tu, thu_them, hoan, da_thu, con_no, hinh_thuc, trang_thai,
                    tat_toan.strftime(FMT) if tat_toan else "", f"TN{int(rng.integers(1, SO_THU_NGAN + 1)):03d}"])

            # --- lỗi dữ liệu cài sẵn cho bảng nhập viện ---
            du = dirty_u[j]
            if du[0] < P["nv_bacsi_null"]:
                row[2] = ""
            if loai != "Ngoại trú" and du[1] < P["nv_ra_null"]:
                row[6], row[7], row[9] = "", "", ""
            elif du[1] > 1 - P["nv_ra_truoc_vao"]:
                row[5], row[6] = row[6], row[5]
                loi.append(["nhap_vien", ma_lk, "thoi_gian_ra_truoc_vao", "hoán đổi thoi_gian_vao/thoi_gian_ra"])
            if du[2] < P["nv_chiphi_x"]:
                hs = int(20 + du[3] * 60)
                row[16] = tong * hs
                loi.append(["nhap_vien", ma_lk, "chi_phi_bat_thuong", f"tong_chi_phi x{hs}, không khớp tổng thành phần"])
            elif du[2] > 1 - P["nv_chiphi_am"]:
                row[16] = -tong
                loi.append(["nhap_vien", ma_lk, "chi_phi_am", "tong_chi_phi < 0"])
            if du[4] < P["nv_icd_sai"]:
                row[8] = ICD_RAC[int(du[5] * len(ICD_RAC))]
                loi.append(["nhap_vien", ma_lk, "ma_icd_khong_hop_le", f"'{row[8]}' (đúng: {prim})"])
            buf["nhap_vien"].append(row)
        if (i + 1) % 2000 == 0:
            flush()
    flush()
    for f in files.values():
        f.close()
    return shard, cnt, dem_loi


# =============================================================================
# 7. FILE README.md MÔ TẢ BỘ DỮ LIỆU (sinh tự động từ SCHEMA và số liệu thực tế của lần chạy)
# =============================================================================
def _md(v, n=45):
    v = str(v).replace("|", "\\|").replace("\n", " ")
    return v if len(v) <= n else v[: n - 1] + "…"


def _dong_mau(a, t):
    """Đọc dòng dữ liệu đầu tiên của bảng (làm cột ví dụ)."""
    ds = sorted(glob.glob(os.path.join(a.out, t, "part-*")))
    path = ds[0] if ds else ""
    try:
        with (gzip.open(path, "rt", encoding="utf-8") if path.endswith(".gz") else open(path, encoding="utf-8")) as f:
            r = csv.reader(f)
            next(r)
            return next(r, [""] * len(HEADERS[t]))
    except (OSError, StopIteration):
        return [""] * len(HEADERS[t])


def _hdfs_raw(a):
    """Thư mục dữ liệu thô trên HDFS: /data/medical/raw/<tên cơ sở dữ liệu> (tên CSDL = tên thư mục đầu ra)."""
    return "/data/medical/raw/" + os.path.basename(os.path.abspath(a.out))


def _ddl_stg(t, a):
    cols = ",\n".join(f"  `{c}` STRING" for c, _, _ in SCHEMA[t])
    return (f"CREATE EXTERNAL TABLE IF NOT EXISTS stg_{t.strip('_')} (\n{cols}\n)\n"
            "ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'\n"
            "WITH SERDEPROPERTIES ('separatorChar' = ',', 'quoteChar' = '\"', 'escapeChar' = '\\\\')\n"
            f"STORED AS TEXTFILE\nLOCATION '{_hdfs_raw(a)}/{t}'\n"
            "TBLPROPERTIES ('skip.header.line.count' = '1');")


def _ddl_orc(t):
    cols = ",\n".join(f"  `{c}` {ty}" for c, ty, _ in SCHEMA[t])
    part = TABLE_INFO[t][3]
    p = "\nPARTITIONED BY (nam INT, thang INT)" if part in HEADERS[t] else ""
    return f"CREATE TABLE IF NOT EXISTS {t.strip('_')} (\n{cols}\n){p}\nSTORED AS ORC\n" \
           "TBLPROPERTIES ('orc.compress' = 'SNAPPY');"


def _insert(t):
    def ex(c, ty):
        v = f"NULLIF(TRIM(`{c}`), '')"
        return v if ty == "STRING" else f"CAST({v} AS {ty})"
    sel = ",\n  ".join(ex(c, ty) for c, ty, _ in SCHEMA[t])
    part = TABLE_INFO[t][3]
    if part in HEADERS[t]:
        return (f"INSERT OVERWRITE TABLE {t.strip('_')} PARTITION (nam, thang)\nSELECT\n  {sel},\n"
                f"  YEAR(`{part}`), MONTH(`{part}`)\nFROM stg_{t.strip('_')};")
    return f"INSERT OVERWRITE TABLE {t.strip('_')}\nSELECT\n  {sel}\nFROM stg_{t.strip('_')};"


def write_readme(a, total, dem_loi, giay):
    ext = ".csv.gz" if a.gzip else ".csv"
    bang = list(SCHEMA)
    L = []
    w = L.append
    w("# Bộ dữ liệu y tế tổng hợp (synthetic)\n")
    w(f"> Sinh tự động bởi `gen_medical_data.py` lúc {datetime.now():%Y-%m-%d %H:%M}, mất {giay:.0f} giây. "
      "Đây là **dữ liệu giả lập** phục vụ học tập và kiểm thử, không phải dữ liệu bệnh nhân thật.\n")
    w("**Lệnh đã chạy** (chạy lại đúng lệnh này với cùng `--seed` sẽ ra dữ liệu giống hệt):\n")
    w(f"```bash\npython {' '.join(os.path.basename(x) if i == 0 else x for i, x in enumerate(sys.argv))}\n```\n")
    w("| Tham số | Giá trị |\n|---|---|")
    for k, v in [("Giai đoạn", f"{a.start} đến {a.end}"), ("Số bệnh nhân", f"{a.patients:,}"),
                 ("Số lượt khám (yêu cầu; thực tế xem mục 1)", f"{a.visits:,}"), ("Số bác sĩ", f"{a.doctors:,}"),
                 ("Danh mục", f"{len(DISEASES)} bệnh ICD-10, {len(KHOA)} khoa, {len(DRUGS)} thuốc, "
                              f"{len(LABS)} xét nghiệm"),
                 ("Vị trí bệnh viện (`--vung-bv`)", a.vung_bv), ("Hệ số lỗi (`--dirty`)", a.dirty),
                 ("Tăng trưởng mỗi năm (`--growth`)", a.growth), ("Thời gian theo dõi mỗi bệnh nhân", f"{THEO_DOI} ngày"),
                 ("Seed", a.seed), ("Id offset", a.id_offset), ("Số thread (shard)", a.parts), ("Giới hạn mỗi file (MB)", a.max_file_mb), ("Nén gzip", "có" if a.gzip else "không")]:
        w(f"| {k} | {v} |")

    w("\n## Mục lục\n")
    for i, x in enumerate(["Tổng quan các bảng", "Cấu trúc thư mục và định dạng file", "Quan hệ giữa các bảng",
                           "Mô tả chi tiết từng bảng", "Danh mục giá trị", "Bảng giá dịch vụ",
                           "Danh mục bệnh ICD-10", "Lỗi dữ liệu cài sẵn", "Truy cập dữ liệu",
                           "Ràng buộc để tự kiểm tra"], 1):
        w(f"{i}. [{x}](#{i}-{x.lower().replace(' ', '-')})")

    w("\n## 1. Tổng quan các bảng\n")
    w("| Bảng | Số dòng | Số cột | Nội dung | Khóa chính | Cột phân vùng năm/tháng đề xuất |\n|---|---:|---:|---|---|---|")
    for t in bang:
        d = TABLE_INFO[t]
        w(f"| [`{t}`](#{t.strip('_').replace('_', '')}) | {total.get(t, 0):,} | {len(HEADERS[t])} | {d[0]} | "
          f"`{d[1]}` | {d[3]} |")

    w("\n## 2. Cấu trúc thư mục và định dạng file\n")
    w("```text")
    w(f"{os.path.basename(os.path.abspath(a.out))}/")
    w("├── README.md            <- file này")
    for t in bang:
        w(f"├── {t + '/':<20} part-{a.ts}_00000{ext} ... part-{a.ts}_{a.parts - 1:02d}NNN{ext}" if t != "bac_si"
          else f"├── {t + '/':<20} part-{a.ts}_00000{ext}")
    w("```\n")
    w("- Mỗi bảng là **một thư mục** gồm nhiều file `part-<timestamp>_TTPPP`, đúng cấu trúc để `hdfs dfs -put` rồi tạo "
      "EXTERNAL TABLE trỏ vào thư mục.")
    w(f"- Tên file: `TT` = 2 chữ số thứ tự thread (shard) chạy song song, `PPP` = 3 chữ số thứ tự phần trong thread đó; "
      f"mỗi file không quá **{a.max_file_mb:g} MB** (lớn hơn thì cắt thành nhiều phần, mỗi phần đều có dòng tiêu đề).")
    w(f"- `<timestamp>` (yyyymmddHHMMSS, lần sinh này: `{a.ts}`) là nhãn thời điểm giả lập của lượt sinh (mặc định 00:00:00 ngày sau ngày cuối của dữ liệu, tức sau ca nhập viện cuối cùng), đặt trước chỉ số phần để sắp xếp theo tên thì các lượt sinh nằm riêng từng nhóm, không phải giờ thực. "
      "Mỗi lần chạy có timestamp mới nên các phần sinh sau không ghi đè phần trước, dùng để bổ sung dữ liệu mới vào HDFS và xóa phần cũ khi cần.")
    w("- CSV, mã hóa UTF-8, phân cách bằng dấu phẩy, **mỗi file có một dòng tiêu đề**; giá trị chứa dấu phẩy "
      "được đặt trong dấu nháy kép (ví dụ `\"Thạc sĩ, Bác sĩ\"`, `\"Đỡ, giảm\"`).")
    w("- **Giá trị rỗng = NULL.** Ngày: `yyyy-MM-dd`; thời điểm: `yyyy-MM-dd HH:mm:ss`; tiền: số nguyên, đơn vị VND.")
    w("- Mã (bệnh nhân, bác sĩ, lượt khám, số điện thoại, thẻ BHYT) phải đọc dạng **chuỗi** để giữ số 0 đầu.")
    w("- Một bệnh nhân và toàn bộ lượt khám của họ luôn nằm trong cùng một số thứ tự file "
      "(2 chữ số đầu của tên file giống nhau, ví dụ `benh_nhan/part-03xxx` ↔ `nhap_vien/part-03xxx` ...).")

    w("\n## 3. Quan hệ giữa các bảng\n")
    w("```mermaid\nerDiagram")
    for x, y, rel, lab in [("benh_nhan", "nhap_vien", "||--o{", "có lượt khám"),
                           ("bac_si", "nhap_vien", "||--o{", "điều trị"),
                           ("nhap_vien", "chan_doan_icd", "||--|{", "có chẩn đoán"),
                           ("nhap_vien", "don_thuoc", "||--o{", "kê đơn"),
                           ("nhap_vien", "xet_nghiem", "||--o{", "chỉ định"),
                           ("nhap_vien", "thanh_toan", "||--o|", "thanh toán"),
                           ("bac_si", "don_thuoc", "||--o{", "kê"),
                           ("bac_si", "xet_nghiem", "||--o{", "chỉ định")]:
        w(f'    {x} {rel} {y} : "{lab}"')
    keys = {"benh_nhan": [("ma_benh_nhan", "PK")], "bac_si": [("ma_bac_si", "PK")],
            "nhap_vien": [("ma_luot_kham", "PK"), ("ma_benh_nhan", "FK"), ("ma_bac_si", "FK")],
            "chan_doan_icd": [("ma_luot_kham", "FK"), ("stt", "")],
            "don_thuoc": [("ma_dong_thuoc", "PK"), ("ma_luot_kham", "FK"), ("ma_bac_si", "FK")],
            "xet_nghiem": [("ma_xet_nghiem", "PK"), ("ma_luot_kham", "FK"), ("ma_bac_si_chi_dinh", "FK")],
            "thanh_toan": [("ma_hoa_don", "PK"), ("ma_luot_kham", "FK")]}
    for t, ks in keys.items():
        w(f"    {t} {{")
        for c, k in ks:
            w(f"        string {c} {k}".rstrip())
        w("    }")
    w("```\n")
    w("- `nhap_vien` là bảng trung tâm (bảng sự kiện). Mỗi lượt khám có ≥ 1 chẩn đoán, 0..n dòng thuốc, "
      "0..n xét nghiệm và đúng 1 hóa đơn `thanh_toan` (trừ ~0,2% bị thiếu - lỗi cài sẵn).")
    w("- Các bảng con đều có sẵn `ma_benh_nhan` để lọc theo bệnh nhân mà không cần JOIN qua `nhap_vien`.")
    w("- Tái nhập viện: tự JOIN `nhap_vien` theo `ma_benh_nhan`, lượt sau có `thoi_gian_vao` trong 30 ngày "
      "kể từ `thoi_gian_ra` của lượt nội trú/cấp cứu trước.")
    w("- Ánh xạ mã ICD -> tên/nhóm bệnh: dùng [Danh mục bệnh](#7-danh-mục-bệnh-icd-10) sau khi chuẩn hóa mã.")

    w("\n## 4. Mô tả chi tiết từng bảng\n")
    for t in bang:
        d = TABLE_INFO[t]
        mau = _dong_mau(a, t)
        w(f'<a id="{t.strip("_").replace("_", "")}"></a>\n### `{t}`\n')
        w(f"{d[0]}.  \n**Khóa chính:** `{d[1]}` · **Khóa ngoại:** {d[2]} · "
          f"**Phân vùng đề xuất:** {d[3]} · **Số dòng:** {total.get(t, 0):,}\n")
        w("| # | Cột | Kiểu đề xuất | Mô tả | Ví dụ |\n|---:|---|---|---|---|")
        for i, ((c, ty, mt), v) in enumerate(zip(SCHEMA[t], mau), 1):
            w(f"| {i} | `{c}` | {ty} | {_md(mt, 200)} | {_md(v) if v != '' else '*(rỗng)*'} |")
        w("")

    w("## 5. Danh mục giá trị\n")
    w("| Cột | Giá trị |\n|---|---|")
    for c, v in [("`khoa`, `chuyen_khoa`", ", ".join(KHOA)),
                 ("`loai_kham`", "Ngoại trú, Nội trú, Cấp cứu"),
                 ("`nhap_vien.ket_qua`", "Hoàn thành khám (ngoại trú); " + ", ".join(KQ_NOI_TRU[0]) +
                  ", Tử vong (nội trú/cấp cứu)"),
                 ("`hoc_vi`", ", ".join(dict.fromkeys(k for _, p in HOC_VI_THEO_TUOI for k in p))),
                 ("`loai_chan_doan`", "Bệnh chính, Bệnh kèm theo"), ("`tinh_chat`", "Mạn tính, Cấp tính"),
                 ("`co_bat_thuong`", "H (cao), L (thấp), rỗng (bình thường)"),
                 ("`nhom_mau`", ", ".join(NHOM_MAU[0])),
                 ("Đối tượng thẻ BHYT (2 ký tự đầu `ma_bhyt`) → mức hưởng",
                  ", ".join(f"{k} → {v:.0%}" for k, v in TY_LE_BHYT.items()) + "; không thẻ → 0%"),
                 ("`hinh_thuc_thanh_toan`", ", ".join(HINH_THUC_TT) + ", Không phát sinh"),
                 ("`trang_thai` (thanh_toan)", "Đã thanh toán, Đã thu nợ, Còn nợ"),
                 ("`ly_do_mien_giam`", "Hộ nghèo (miễn 100% phần người bệnh trả), Hoàn cảnh khó khăn, Chính sách")]:
        w(f"| {c} | {v} |")

    w("\n## 6. Bảng giá dịch vụ\n")
    w(f"- Tiền khám: " + ", ".join(f"{k} {v:,}đ" for k, v in PHI_KHAM.items()) +
      f"; phụ thu khám theo yêu cầu {PHI_KHAM_DICH_VU:,}đ (BHYT không chi trả).")
    w(f"- Tiền giường/ngày: mặc định {GIA_GIUONG_MAC_DINH:,}đ; " +
      ", ".join(f"{k} {v:,}đ" for k, v in GIA_GIUONG.items()) + ".")
    w("- Tạm ứng nội trú/cấp cứu theo bội số 500.000đ.\n")
    w("<details><summary>Phẫu thuật/thủ thuật theo bệnh</summary>\n")
    w("| Mã ICD | Phẫu thuật/thủ thuật | Giá (VND) | Xác suất thực hiện |\n|---|---|---:|---:|")
    for k, (ten, gia, pr, _) in THU_THUAT.items():
        w(f"| {k} | {ten} | {gia:,} | {pr:.0%} |")
    w("\n</details>\n\n<details><summary>Giá xét nghiệm</summary>\n")
    w("| Xét nghiệm | Đơn vị | Ngưỡng tham chiếu | Giá (VND) |\n|---|---|---|---:|")
    for k, (u, lo, hi, _) in LABS.items():
        w(f"| {k} | {u} | {lo} - {hi} | {GIA_XN[k]:,} |")
    w("\n</details>\n")

    w("## 7. Danh mục bệnh ICD-10\n")
    w("Mã trong dữ liệu có thể bị ghi không chuẩn; sau khi chuẩn hóa (`I219` → `I21.9`) sẽ khớp với bảng dưới.\n")
    w("<details><summary>Xem danh mục " + str(len(DISEASES)) + " bệnh</summary>\n")
    w("| Mã | Tên bệnh | Khoa | Tính chất |\n|---|---|---|---|")
    for k in sorted(DISEASES):
        dz = DISEASES[k]
        w(f"| {k} | {dz['ten']} | {dz['khoa']} | {'Mạn tính' if dz['man'] else 'Cấp tính'} |")
    w("\n</details>\n")

    w("## 8. Lỗi dữ liệu cài sẵn\n")
    if a.dirty == 0:
        w("Bộ dữ liệu được sinh với `--dirty 0`: **không cài lỗi** (ngoài mã ICD ghi không chuẩn).\n")
    else:
        w("Mỗi lỗi (trừ NULL) được ghi lại trong `_loi_da_cai` để đối chiếu kết quả kiểm tra chất lượng.\n")
        w("| `loai_loi` | Bảng | Mô tả | Gợi ý phát hiện | Số lượng |\n|---|---|---|---|---:|")
        for k, (b, mt, cach) in MO_TA_LOI.items():
            w(f"| `{k}` | {b} | {mt} | {_md(cach, 120)} | {dem_loi.get(k, 0):,} |")
        w("\n**NULL cài có chủ đích** (đếm trực tiếp bằng `SUM(CASE WHEN c IS NULL ...)`):\n")
        w("| Cột | Tỉ lệ NULL cài thêm |\n|---|---:|")
        for c, k in NULL_CO_CHU_DICH.items():
            w(f"| `{c}` | {DIRTY[k] * a.dirty:.2%} |")
    w("\nNgoài ra `ma_icd` / `ma_icd_chinh` luôn có ~30% mã **đúng nhưng ghi không chuẩn** (thiếu dấu chấm, "
      "chữ thường, khoảng trắng, dấu phẩy) - đây là đầu vào cho UDF chuẩn hóa, không tính là lỗi.\n")

    w("## 9. Truy cập dữ liệu\n")
    w("### Python (pandas)\n```python\nimport glob, pandas as pd\n\n"
      "def doc_bang(thu_muc, bang):\n"
      "    files = sorted(glob.glob(f\"{thu_muc}/{bang}/part-*\"))\n"
      "    return pd.concat((pd.read_csv(f, dtype=str, keep_default_na=False) for f in files), ignore_index=True)\n\n"
      f"nv = doc_bang(\"{a.out}\", \"nhap_vien\")      # mọi cột là chuỗi; ép kiểu khi cần\n"
      "nv[\"tong_chi_phi\"] = pd.to_numeric(nv[\"tong_chi_phi\"], errors=\"coerce\")\n```\n")
    w("### PySpark\n```python\ndf = (spark.read.option(\"header\", True).option(\"quote\", '\"').option(\"escape\", '\"')\n"
      f"      .csv(\"hdfs://{_hdfs_raw(a)}/nhap_vien\"))\n```\n")
    w(f"### Đưa lên HDFS\n```bash\nhdfs dfs -mkdir -p {_hdfs_raw(a)}\n"
      f"hdfs dfs -put {a.out}/{{{','.join(bang)}}} {_hdfs_raw(a)}/\n```\n"
      "Mỗi lần sinh thêm dữ liệu, các phần mới có timestamp khác nên `-put` vào cùng thư mục không ghi đè phần cũ "
      "(đặt cờ `-f` chỉ khi muốn ghi đè). Muốn xoay vòng bộ nhớ thì xóa các phần cũ theo timestamp trong tên file.\n")
    w("### Hive: bảng staging (đọc CSV thô)\n")
    w("`OpenCSVSerde` cần thiết vì nhiều giá trị chứa dấu phẩy; SerDe này đọc **mọi cột là STRING** và giá trị rỗng "
      "là chuỗi `''` (không tự thành NULL), nên khi chuyển sang ORC dùng `NULLIF(TRIM(c), '')` rồi `CAST`. "
      "Hive đọc trực tiếp được file `.gz`.\n")
    w("<details><summary>DDL staging cho tất cả các bảng</summary>\n\n```sql")
    for t in bang:
        w(_ddl_stg(t, a) + "\n")
    w("```\n</details>\n")
    w("### Hive: bảng ORC phân vùng năm/tháng\n")
    w("<details><summary>DDL ORC và lệnh nạp cho tất cả các bảng</summary>\n\n```sql")
    w("SET hive.exec.dynamic.partition = true;\nSET hive.exec.dynamic.partition.mode = nonstrict;\n"
      "SET hive.exec.max.dynamic.partitions = 2000;\nSET hive.exec.max.dynamic.partitions.pernode = 500;\n")
    for t in bang:
        w(_ddl_orc(t) + "\n")
        w(_insert(t) + "\n")
    w("```\n</details>\n")
    w("> Lưu ý: cột `ma_icd` nên được chuẩn hóa bằng UDF ngay trong câu `INSERT ... SELECT`.\n")

    w("## 10. Ràng buộc để tự kiểm tra\n")
    w("Các đẳng thức sau đúng với mọi bản ghi **không bị cài lỗi**:\n")
    for x in ["`nhap_vien.tong_chi_phi = tien_kham + tien_giuong + tien_thu_thuat + tien_xet_nghiem + tien_thuoc`",
              "`nhap_vien.bhyt_chi_tra + benh_nhan_chi_tra = tong_chi_phi`",
              "`nhap_vien.tien_thuoc = SUM(don_thuoc.thanh_tien)` và `tien_xet_nghiem = SUM(xet_nghiem.don_gia)` "
              "theo `ma_luot_kham`",
              "`thanh_toan.tong_chi_phi = nhap_vien.tong_chi_phi` (chênh lệch ⇒ lỗi chi phí ở `nhap_vien`)",
              "`thanh_toan.benh_nhan_phai_tra = tong_chi_phi - bhyt_chi_tra - mien_giam`",
              "`thu_them - hoan_tra = benh_nhan_phai_tra - da_tam_ung` và `da_thu = thu_them - con_no`",
              "`trang_thai = 'Còn nợ'` ⇔ `ngay_tat_toan` rỗng",
              "`thoi_gian_ra >= thoi_gian_vao`; ngoại trú có `so_ngay_dieu_tri = 0`",
              "Không có lượt khám nào của cùng bệnh nhân chồng lấn thời gian; `Tử vong` chỉ ở lượt cuối của bệnh nhân",
              "Bệnh theo giới (sản khoa, tuyến tiền liệt...) chỉ xuất hiện đúng giới; bác sĩ luôn thuộc đúng khoa "
              "của lượt khám",
              "Mỗi `ma_luot_kham` xuất hiện đúng một lần trong `thanh_toan` (trừ lỗi `thieu_hoa_don`)"]:
        w(f"- {x}")
    w("")
    with open(os.path.join(a.out, "README.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(L))


# =============================================================================
# 8. MAIN
# =============================================================================
def main():
    ap = argparse.ArgumentParser(description="Sinh dữ liệu y tế tổng hợp (song song)")
    ap.add_argument("--patients", type=int, default=50_000, help="số bệnh nhân (mặc định 50.000)")
    ap.add_argument("--visits", type=int, default=501_000,
                    help="số lượt khám/ca nhập viện yêu cầu (mặc định 501.000; số sinh ra ít hơn một chút "
                         "vì bệnh nhân tử vong không còn lượt khám sau đó)")
    ap.add_argument("--doctors", type=int, default=3_000)
    ap.add_argument("--start", default="2020-01-01")
    ap.add_argument("--end", default="2025-12-31")
    ap.add_argument("--growth", type=float, default=0.04,
                    help="tỉ lệ tăng bệnh nhân/lượt khám mỗi năm (mặc định 0.04 = 4%%; 0 = ổn định)")
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--locale", default="vi_VN")
    ap.add_argument("--out", default=os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "medical_data", "benh_vien_demo"),
                    help="thư mục đầu ra (mặc định <thư mục dự án>/medical_data/benh_vien_demo; tên thư mục cũng là tên cơ sở dữ liệu trên HDFS)")
    ap.add_argument("--id-offset", type=int, default=0,
                    help="cộng thêm số này vào số thứ tự của mã bệnh nhân, bác sĩ, lượt khám, hóa đơn, đơn thuốc và xét nghiệm để các lượt sinh "
                         "sau không trùng mã với lượt trước khi bổ sung dữ liệu; nên đặt >= số lượt khám đã sinh trước đó (ví dụ 1000000)")
    ap.add_argument("--timestamp", default=None, metavar="YYYYMMDDHHMMSS",
                    help="nhãn thời điểm giả lập gắn vào tên file (mặc định: 00:00:00 ngày sau --end, tức sau ca nhập viện cuối cùng); "
                         "đặt giá trị để chọn thời điểm khác")
    ap.add_argument("--parts", type=int, default=10, help="số thread/shard sinh song song (mỗi thread ghi một hoặc nhiều file part)")
    ap.add_argument("--workers", type=int, default=max(1, min(os.cpu_count() or 1, 8)), help="số tiến trình song song")
    ap.add_argument("--gzip", action="store_true", help="xuất .csv.gz")
    ap.add_argument("--max-file-mb", type=float, default=200,
                    help="dung lượng tối đa mỗi file (MB, sau nén nếu có --gzip); lớn hơn thì cắt thành nhiều phần "
                         "part-<thread 2 chữ số><phần 3 chữ số>; 0 = không cắt")
    ap.add_argument("--vung-bv", default="toan_quoc", choices=list(VUNG_BV),
                    help="vị trí bệnh viện -> tỉ lệ vùng miền của tên bệnh nhân/bác sĩ (Hoàng/Huỳnh, Vũ/Võ...)")
    ap.add_argument("--dirty", type=float, default=1.0,
                    help="hệ số tỉ lệ lỗi dữ liệu cài sẵn (0 = dữ liệu sạch, 1 = mặc định, 2 = gấp đôi)")
    a = ap.parse_args()
    if not 0 <= a.growth <= 1:
        ap.error("--growth phải trong khoảng 0..1")
    if a.visits < a.patients:
        ap.error("--visits phải >= --patients")
    if a.doctors < 3 * len(KHOA):
        ap.error(f"--doctors phải >= {3 * len(KHOA)}")
    a.parts = max(1, min(a.parts, a.patients))
    if a.id_offset < 0:
        ap.error("--id-offset phải >= 0")
    if a.timestamp is not None:
        try:
            datetime.strptime(a.timestamp, "%Y%m%d%H%M%S")
        except ValueError:
            ap.error("--timestamp phải có dạng YYYYMMDDHHMMSS, ví dụ 20261202101530")

    for k in HEADERS:
        os.makedirs(os.path.join(a.out, k), exist_ok=True)
        for f in glob.glob(os.path.join(a.out, k, ".part-*.tmp")):    # dọn file tạm sót lại của lần chạy bị dừng giữa chừng
            os.remove(f)
    print(f"Danh mục: {len(DISEASES)} bệnh ({len(CHRONIC)} mạn, {len(ACUTE)} cấp), {len(KHOA)} khoa, "
          f"{len(DRUGS)} thuốc, {len(LABS)} xét nghiệm")
    t0 = time.time()
    roster = doctor_roster(a.doctors, a.seed, a.id_offset)
    write_doctors(a, roster)

    # chia bệnh nhân và lượt khám cho các shard
    pb = np.linspace(0, a.patients, a.parts + 1).astype(int)
    vb = np.round(np.linspace(0, a.visits, a.parts + 1)).astype(int)
    jobs, vid0 = [], 0
    for s in range(a.parts):
        p0, p1 = int(pb[s]), int(pb[s + 1])
        nv = max(int(vb[s + 1] - vb[s]), p1 - p0)
        jobs.append((s, p0, p1, nv, vid0))
        vid0 += nv
    total = {k: 0 for k in HEADERS}
    total["bac_si"] = a.doctors
    dem_loi = Counter()
    print(f"Sinh {a.patients:,} bệnh nhân / {a.visits:,} lượt khám trong {a.parts} phần, {a.workers} tiến trình...")
    with ProcessPoolExecutor(max_workers=a.workers) as ex:
        futs = [ex.submit(run_shard, *job, a, roster) for job in jobs]
        done = 0
        for fu in as_completed(futs):
            s, cnt, dl = fu.result()
            done += 1
            dem_loi.update(dl)
            for k, v in cnt.items():
                total[k] += v
            print(f"  xong phần {s:>3} ({done}/{a.parts})  {time.time() - t0:7.1f}s", flush=True)
    a.ts = hoan_tat_ten_file(a.out, a.timestamp or ts_mac_dinh(a.end))                         # đổi .tmp -> part-<timestamp>_TTPPP
    print(f"\nHoàn tất sau {time.time() - t0:.1f}s. Thư mục: {os.path.abspath(a.out)} (timestamp {a.ts})")
    for k in HEADERS:
        print(f"  {k:<14}{total[k]:>14,}")
    write_readme(a, total, dem_loi, time.time() - t0)
    print(f"  Mô tả bộ dữ liệu: {os.path.join(a.out, 'README.md')}")


if __name__ == "__main__":
    main()