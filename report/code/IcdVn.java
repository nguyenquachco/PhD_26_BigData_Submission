// IcdVn.java - UDF của Hive: chuẩn hóa mã ICD-10 và đổi sang tên bệnh tiếng Việt (tra bảng icd10_vi.csv).
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.util.HashMap;
import org.apache.hadoop.hive.ql.exec.UDF;
import org.apache.hadoop.io.Text;

// JAVA: mọi biến và hàm phải nằm trong class (không có hàm tự do như C).
// Class của ta là một UDF của Hive nên Hive biết gọi hàm evaluate() bên dưới.
public class IcdVn extends UDF {

    // Bảng tra cứu: dòng i của file CSV nằm ở chỉ số i của hai mảng.
    static String[] normalizedCodes = new String[20000];   // mã chuẩn, ví dụ "I21.9"
    static String[] diseaseNames = new String[20000];      // tên bệnh tiếng Việt
    static int numCodes = 0;                               // số mã đã đọc

    // Dùng HashMap để tìm theo khóa rất nhanh (cần vì hàm được gọi cho hàng triệu dòng).
    // Khóa: mã viết liền không dấu chấm ("I219"), giá trị: chỉ số trong hai mảng trên.
    static HashMap<String, Integer> indexByKey = new HashMap<String, Integer>();

    // Khối `static { }` tự chạy đúng một lần khi class được nạp: đọc file CSV vào bộ nhớ.
    static {
        // Sử dụng try/catch để bắt lỗi đong khi đọc file, nếu không có sẽ báo lỗi Java và Hive dừng.
        try {   
            // File icd10_vi.csv nằm bên trong file .jar, ta dùng getResourceAsStream mở. Bọc thêm để đọc từng dòng chữ UTF-8.
            BufferedReader reader = new BufferedReader(new InputStreamReader(IcdVn.class.getResourceAsStream("/icd10_vi.csv"), "UTF-8"));
            String line = reader.readLine();                // dòng tiêu đề, bỏ qua
            while ((line = reader.readLine()) != null) {    // readLine() trả về null khi hết file 
                String[] columns = splitCsvLine(line);      // cột 0: mã không dấu chấm, cột 1: mã chuẩn, cột 3: tên bệnh
                normalizedCodes[numCodes] = columns[1];
                diseaseNames[numCodes] = columns[3];
                indexByKey.put(columns[0], numCodes);
                numCodes++;
            }
            reader.close();
        } catch (Exception e) {
            throw new RuntimeException("Không đọc được icd10_vi.csv trong file jar", e);   // Lỗi: throw báo lỗi lên cho Hive
        }
    }

    // Tách một dòng CSV thành các cột (dấu phẩy nằm trong cặp dấu nháy kép không phải dấu phân cách).
    static String[] splitCsvLine(String line) {
        String[] columns = new String[12];         // file CSV có 12 cột
        int count = 0;                             // số cột đã tách
        StringBuilder buffer = new StringBuilder();   // Do String không sửa được, ta dùng StringBuilder cho nối thêm từng ký tự
        boolean inQuotes = false;
        for (int i = 0; i < line.length(); i++) {  
            char ch = line.charAt(i);              
            if (ch == '"') {
                inQuotes = !inQuotes;
            } else if (ch == ',' && !inQuotes) {
                columns[count++] = buffer.toString();
                buffer.setLength(0);               // Xóa bộ đệm để nối cột tiếp theo
            } else {
                buffer.append(ch);
            }
        }
        columns[count] = buffer.toString();
        return columns;
    }

    // Chuẩn hóa mã nhập tay rồi tra bảng. Trả về chỉ số trong bảng, hoặc -1 nếu mã sai hoặc không có trong bảng.
    // Ví dụ "i21,9", " I219 ", "I21.9" đều cho cùng kết quả. Mã rác (XYZ, I999, 123...) không có trong bảng nên cho -1.
    static int findIndex(String code) {
        if (code == null) {                        // Chuỗi null được Hive truyền khi ô dữ liệu là NULL
            return -1;
        }
        StringBuilder key = new StringBuilder();   // mã sau khi chuẩn hóa
        for (int i = 0; i < code.length(); i++) {
            char ch = code.charAt(i);
            if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' || ch == '.' || ch == ',' || ch == '/' || ch == '*' || ch == '\u2020') {
                continue;                          // bỏ khoảng trắng, dấu chấm, phẩy, gạch chéo, dấu * và † (mã '\u2020' là ký tự Unicode cho dấu †)
            }
            if (ch >= 'a' && ch <= 'z') {
                ch = (char) (ch - 32);             // chữ thường -> HOA
            }
            key.append(ch);
        }
        Integer idx = indexByKey.get(key.toString());   
        return idx == null ? -1 : idx;             
    }

    // Mã chuẩn hóa, ví dụ "i219" -> "I21.9"; null nếu mã sai
    static String normalize(String code) {
        int idx = findIndex(code);
        return idx < 0 ? null : normalizedCodes[idx];
    }

    // Tên bệnh tiếng Việt; null nếu mã sai
    static String diseaseName(String code) {
        int idx = findIndex(code);
        return idx < 0 ? null : diseaseNames[idx];
    }

    // Hai hàm Hive gọi cho MỖI dòng dữ liệu (Hive tìm theo đúng tên evaluate, nên tên này không đổi được).
    // Hàm nhận về tham số kiểu Text là kiểu chuỗi của Hadoop mà Hive dùng để đưa chuỗi vào/ra hàm; đổi qua String bằng toString().
    // icd_vn(ma_icd) -> tên bệnh tiếng Việt, NULL nếu mã sai
    public Text evaluate(Text code) {
        if (code == null) {
            return null;
        }
        String result = diseaseName(code.toString());
        return result == null ? null : new Text(result);   // JAVA: `new` tạo đối tượng mới, không cần free
    }

    // icd_vn(ma_icd, 'ma') -> mã đã chuẩn hóa (ví dụ I21.9); tham số thứ hai khác 'ma' thì trả tên bệnh
    public Text evaluate(Text code, Text mode) {
        if (code == null) {
            return null;
        }
        String result = (mode != null && mode.toString().equals("ma")) ? normalize(code.toString()) : diseaseName(code.toString());
        return result == null ? null : new Text(result);
    }
}
