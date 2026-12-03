// IcdVnTest.java - Kiểm thử IcdVn. Chạy bằng build.sh. Có lỗi thì in "LỖI ..." và kết thúc với mã thoát 1.
public class IcdVnTest {
    static int errorCount = 0;         // số phép kiểm tra sai

    // So sánh kết quả thực tế với kết quả mong đợi (cả hai có thể là null).
    static void check(String label, String expected, String actual) {
        boolean matches = (expected == null) ? (actual == null) : expected.equals(actual);
        if (!matches) {
            System.out.println("LỖI " + label + ": mong đợi [" + expected + "] nhận được [" + actual + "]");  
            errorCount++;
        }
    }

    public static void main(String[] args) {
        // 1. Các cách viết khác nhau của cùng một mã I21.9
        String[] spellings = {"I21.9", "I219", "i21.9", " I21.9 ", "I21,9", "i219 ", "I 21.9", "I21/9"};
        for (int i = 0; i < spellings.length; i++) {  
            check("normalize(" + spellings[i] + ")", "I21.9", IcdVn.normalize(spellings[i]));
        }
        check("mã 3 ký tự", "N40", IcdVn.normalize("n40"));
        check("dấu dao găm", "A06.4", IcdVn.normalize("A06.4\u2020"));
        check("dấu sao", "A18.0", IcdVn.normalize("A18.0*"));

        // 2. Mã rác hoặc không có trong bảng -> null 
        String[] garbage = {"", "   ", "XYZ", "I999", "123", "N/A", "??", "I21.99999", "ZZ9.9", "A00.00X1"};
        for (int i = 0; i < garbage.length; i++) {
            check("rác(" + garbage[i] + ")", null, IcdVn.normalize(garbage[i]));
        }
        check("null", null, IcdVn.normalize(null));

        // 3. Tên bệnh (chính xác theo bảng ICD-10 tiếng Việt) của một số mã
        check("tên I219", "Nhồi máu cơ tim cấp tính, không xác định", IcdVn.diseaseName("i219"));
        check("tên A97 (Dengue)", "Bệnh sốt xuất huyết Dengue", IcdVn.diseaseName("a97"));

        // 4. Hai hàm mà Hive gọi (dùng kiểu Text của Hive)
        IcdVn udf = new IcdVn();         
        check("evaluate(Text)", "Bệnh sốt xuất huyết Dengue", udf.evaluate(new org.apache.hadoop.io.Text("A97")).toString());
        check("evaluate(Text,'ma')", "A97", udf.evaluate(new org.apache.hadoop.io.Text("a97"), new org.apache.hadoop.io.Text("ma")).toString());
        check("evaluate(null)", null, udf.evaluate((org.apache.hadoop.io.Text) null) == null ? null : "khác null");

        // 5. Toàn bộ bảng: mọi mã phải tra ngược đúng ở nhiều cách viết
        for (int i = 0; i < IcdVn.numCodes; i++) {
            String code = IcdVn.normalizedCodes[i];
            check("bảng[" + i + "] đúng", code, IcdVn.normalize(code));
            check("bảng[" + i + "] không dấu chấm", code, IcdVn.normalize(code.replace(".", "")));
            check("bảng[" + i + "] chữ thường", code, IcdVn.normalize(code.toLowerCase()));
            check("bảng[" + i + "] tên", IcdVn.diseaseNames[i], IcdVn.diseaseName(code));
        }
        check("số mã trong bảng", "15844", String.valueOf(IcdVn.numCodes));

        System.out.println(errorCount == 0 ? "TẤT CẢ ĐỀU ĐÚNG (" + IcdVn.numCodes + " mã trong bảng)" : "CÓ " + errorCount + " LỖI");
        System.exit(errorCount == 0 ? 0 : 1);    
    }
}
