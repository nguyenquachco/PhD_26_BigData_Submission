# Cụm Hadoop + Hive + Superset trên Ubuntu trần

Bộ script dựng cụm từ **máy chỉ có Ubuntu và mạng**, chia theo vai trò. Chạy được trên:
- máy thật hoặc máy ảo Ubuntu 22.04/24.04 nối mạng nội bộ (có internet), hoặc
- container Docker tạo từ image chỉ có Ubuntu (không cài thêm gì).

Script không phụ thuộc Docker: Docker chỉ dùng để giả lập "máy mới cài Ubuntu".

## Cấu trúc

```
ubuntu-cluster/
├── docker/                     (chỉ dùng khi giả lập bằng Docker, chạy trên máy có Docker)
│   ├── Dockerfile.ubuntu-base  image chỉ có Ubuntu
│   ├── build-image.sh          dựng image ubuntu-base:24.04
│   ├── create-container.sh     tạo 1 container (tên máy, IP, cổng, volume), chép script vào, mở bash
│   ├── create-cluster.sh       tạo cả bộ container: master, worker1..N, postgres, hiveserver2, superset, client
│   └── remove-cluster.sh       xoá container (giữ volume; --purge để xoá cả dữ liệu)
└── scripts/                    (chép cả thư mục này vào từng máy / container)
    ├── common.sh               điểm vào thư viện: giá trị mặc định + nạp các module trong lib/ (đừng chạy trực tiếp)
    ├── lib/
    │   ├── log.sh              ghi log màu, bắt lỗi, tự nâng quyền root
    │   ├── args.sh             đọc tham số dòng lệnh, nạp cấu hình đã lưu
    │   ├── network.sh          tên máy, IP, /etc/hosts, IP tĩnh (netplan)
    │   ├── system.sh           gói apt, user, run_as, chờ cổng, lưu cấu hình
    │   ├── ssh.sh              sshd và khoá SSH không mật khẩu
    │   ├── download.sh         tìm bộ cài trong downloads/ hoặc tải về; cài Java/Hadoop/Hive/Tez/Spark/JDBC
    │   ├── hadoop-conf.sh      ghi core/hdfs/yarn/mapred/capacity-scheduler và hadoop-env.sh
    │   └── daemon.sh           bật/tắt/kiểm tra tiến trình
    ├── setup-master.sh   / start-master.sh        NameNode, ResourceManager, JobHistory (+Spark client)
    ├── setup-worker.sh   / start-worker.sh        DataNode, NodeManager
    ├── setup-postgres.sh / start-postgres.sh      PostgreSQL (metadata của Hive và Superset)
    ├── setup-hiveserver2.sh / start-hiveserver2.sh  Hive Metastore + HiveServer2 (Tez)
    ├── setup-superset.sh / start-superset.sh      Superset
    ├── setup-client.sh   / start-client.sh        máy khách: Python, .venv, Streamlit, PyHive, code-server (không cài Hadoop)
    ├── client/example/         ứng dụng Streamlit mẫu (chép vào FinalProject/example khi setup-client)
    ├── setup-ssh.sh            tạo SSH không mật khẩu cho user hadoop giữa các máy
    └── downloads/              đặt bộ cài ở đây (tuỳ chọn)
```

## Cách 1: giả lập bằng Docker (khuyến nghị chạy trong WSL Ubuntu hoặc Linux)

```bash
cd docker
./build-image.sh                  # tạo image ubuntu-base:24.04 (chỉ Ubuntu)
./create-cluster.sh 2             # tạo master, worker1, worker2, postgres, hiveserver2, superset, client
docker exec -it master bash       # mở cửa sổ bash của máy master (mở lại bao nhiêu lần cũng được)
```

Hoặc tạo từng máy: `./create-container.sh master --ip 172.30.0.10 -p 9870:9870 -p 8088:8088` (xong sẽ mở bash).
Container chạy bằng `-dit` nên bash không bị Docker tắt; thoát phiên `exec` không làm container dừng.
Mạng Docker `hadoopnet` (172.30.0.0/24) được tạo tự động; Docker cấp đúng IP bạn chỉ định.
Script nằm sẵn ở `/opt/cluster-scripts` trong container. Thư mục `scripts/downloads` của máy chủ được gắn chung
vào mọi container, nên bộ cài chỉ tải một lần.

## Cách 2: nhóm máy Ubuntu thật

Chép thư mục `scripts/` vào từng máy (scp, rsync...), rồi chạy script đúng vai trò bằng `sudo`.
Thêm `--set-static-ip` nếu muốn script đặt IP tĩnh bằng netplan (cẩn thận khi đang kết nối từ xa).

## Thứ tự chạy

Trong mỗi máy: **cài đặt (một lần)** rồi **khởi chạy**. Cài đặt các máy theo thứ tự bất kỳ, khởi chạy theo thứ tự dưới.

| # | Máy | Cài đặt | Khởi chạy |
|---|-----|---------|-----------|
| 1 | postgres    | `sudo ./setup-postgres.sh`    | `sudo ./start-postgres.sh` |
| 2 | master      | `sudo ./setup-master.sh`      | `sudo ./start-master.sh` |
| 3 | worker1, 2… | `sudo ./setup-worker.sh --hostname worker1` | `sudo ./start-worker.sh` |
| 4 | hiveserver2 | `sudo ./setup-hiveserver2.sh` | `sudo ./start-hiveserver2.sh` |
| 5 | superset    | `sudo ./setup-superset.sh`    | `sudo ./start-superset.sh` |
| 6 | client      | `sudo ./setup-client.sh`      | `sudo ./start-client.sh` (xem mục "Máy client") |

Mọi script `start-*.sh` nhận thêm `stop`, `status`, `restart`: `sudo ./start-worker.sh status`.
Chạy `./setup-xxx.sh --help` để xem hết tham số.

Với ví dụ Docker mặc định, không cần tham số nào. Nếu bạn dùng tên máy/IP khác, **truyền cùng một bộ tham số
mạng cho mọi máy**, ví dụ:

```bash
P='--master-host nn --master-ip 10.0.0.10 --workers dn1=10.0.0.11,dn2=10.0.0.12 --postgres-ip 10.0.0.20 --hive-ip 10.0.0.30 --superset-ip 10.0.0.40'
sudo ./setup-master.sh   --hostname nn  --ip 10.0.0.10 $P
sudo ./setup-worker.sh   --hostname dn1 --ip 10.0.0.11 $P
```

## Tham số mạng và tên máy

| Tham số | Mặc định | Ý nghĩa |
|---|---|---|
| `--hostname` / `--ip` | tuỳ vai trò | tên và IP của chính máy này |
| `--master-host` / `--master-ip` | master / 172.30.0.10 | |
| `--workers "tên=ip,tên=ip"` | worker1=172.30.0.11,worker2=172.30.0.12 | danh sách worker (giống nhau trên mọi máy) |
| `--postgres-host/-ip` | postgres / 172.30.0.20 | |
| `--hive-host/-ip` | hiveserver2 / 172.30.0.30 | |
| `--superset-host/-ip` | superset / 172.30.0.40 | |
| `--client-host/-ip` | client / 172.30.0.50 | |
| `--extra-hosts "ip=tên,..."` | trống | thêm vào `/etc/hosts` |
| `--hadoop-password` | hadoop | mật khẩu user `hadoop` (để copy khoá SSH) |
| `--yarn-mem` / `--yarn-vcores` | 3072 / 4 | tài nguyên YARN của mỗi worker |
| `--set-static-ip --iface --prefix --gateway --dns` | tắt | đặt IP tĩnh bằng netplan (máy thật) |

Mỗi script tự ghi các dòng cần thiết vào `/etc/hosts` (khối `hadoop-cluster`), nên không cần DNS.
Trong container, IP và tên máy do Docker cấp (script chỉ kiểm tra và cảnh báo nếu khác tham số).
Cấu hình đã dùng được lưu ở `/etc/hadoop-cluster.env` để các script `start-*` dùng lại.

## Bộ cài và phiên bản

Phiên bản mặc định nằm ở **đầu mỗi script**:

| Phần mềm | Mặc định | Ghi đè |
|---|---|---|
| Java | 17 | `--java-version` |
| Hadoop | 3.5.0 | `--hadoop-version` |
| Hive | 4.1.0 | `--hive-version` |
| Driver JDBC PostgreSQL | 42.7.4 | `--jdbc-version` |
| Spark | 4.3.0 (cài trên master, tắt bằng `--no-spark`) | `--spark-version` |
| Tez (Hive 4 cần để chạy truy vấn) | 0.10.5 | `--tez-version` |
| Superset | 4.1.2 (Python 3.11 qua `uv`) | `--superset-version`, `--python-version` |

Với Java, Hadoop, Hive, Spark, Tez và driver JDBC, mỗi script làm theo thứ tự:
1. Tìm bộ cài trong thư mục `downloads/` cạnh script (ví dụ `hadoop-3.5.0.tar.gz`, `apache-hive-4.1.0-bin.tar.gz`,
   `spark-4.3.0-bin-hadoop3.tgz`, `apache-tez-0.10.5-bin.tar.gz`, `postgresql-42.7.4.jar`,
   `OpenJDK17U-jdk_x64_linux_hotspot_*.tar.gz`). **Phiên bản được đọc từ tên file** và thay cho mặc định.
   Nếu có nhiều file thì chọn bản mới nhất. Nếu bạn nêu rõ `--hadoop-version X` thì chỉ nhận file đúng bản X.
2. Không thấy thì tải từ trang chủ (dlcdn.apache.org, rồi downloads.apache.org, rồi archive.apache.org;
   Java từ Adoptium Temurin; driver từ jdbc.postgresql.org rồi Maven Central) và lưu vào `downloads/`.
3. Riêng Java: nếu không tải được thì dùng gói `openjdk-<phiên bản>-jdk-headless` của Ubuntu.

PostgreSQL server, Python, SSH và các công cụ nền tảng cài bằng `apt`.

## Những gì script thiết lập

- Người dùng `hadoop` (mật khẩu `--hadoop-password`), thư mục dữ liệu `/data/hadoop`, log `/var/log/hadoop-cluster`.
- `sshd` (khởi chạy trực tiếp, không cần systemd), khoá ed25519 cho user `hadoop`, `known_hosts` tự chấp nhận.
  `start-master.sh` và `start-worker.sh` gọi `setup-ssh.sh` để copy khoá tới các nút khác; chạy lại thủ công được.
- Cấu hình Hadoop `core-site.xml`, `hdfs-site.xml`, `yarn-site.xml`, `mapred-site.xml`, `capacity-scheduler.xml`,
  `workers`, `hadoop-env.sh` (có `--add-opens` cho Java 17); Hive `hive-site.xml`, `tez-site.xml`, `hive-env.sh`;
  Superset `superset_config.py`. Tất cả sinh từ tham số, sửa file rồi `start-xxx.sh restart` nếu cần chỉnh.
- PostgreSQL: user/CSDL `hive`/`metastore` và `superset`/`superset`.
- Lần `start` đầu: format HDFS, tạo thư mục HDFS, đẩy thư viện Tez lên `/apps/tez`, khởi tạo schema metastore,
  tạo tài khoản admin Superset và kết nối "Hive" tới HiveServer2.

## Kiểm tra cụm

```bash
# trên master
su - hadoop -c 'hdfs dfsadmin -report | head -20; yarn node -list'
su - hadoop -c 'hadoop jar $HADOOP_HOME/share/hadoop/mapreduce/hadoop-mapreduce-examples-*.jar pi 2 100'
# trên hiveserver2
su - hadoop -c "beeline -u jdbc:hive2://localhost:10000 -n hadoop -e 'create table t(a int); insert into t values (1),(2); select count(*) from t;'"
```
Web: HDFS `:9870`, YARN `:8088`, JobHistory `:19888`, HiveServer2 `:10002`, Superset `:8088` trong container
(`create-cluster.sh` mở ra `http://localhost:8089`; đăng nhập admin / admin).
Superset: Settings → Database Connections đã có "Hive"; mở SQL Lab để chạy truy vấn, tạo Dataset và Chart từ bảng Hive.

## Đã kiểm thử đến đâu

Đã chạy thật các script trên một máy Ubuntu 24.04 (một máy, các vai trò đặt chung một IP, Java 17, Hadoop 3.5.0,
Hive 4.1.0, Tez 0.10.5, Superset 4.1.2, PostgreSQL 16): cài đặt và khởi chạy master, worker, postgres, hiveserver2,
superset; HDFS và YARN lên, chạy được job MapReduce `pi`; Hive tạo bảng, `insert` và `select ... group by` chạy trên Tez;
Superset đăng nhập được và truy vấn Hive qua PyHive; `setup-ssh.sh` tạo được SSH không mật khẩu.
**Chưa kiểm thử:** script `docker/*.sh` (môi trường thử không có Docker daemon, mới chỉ kiểm tra cú pháp),
cụm nhiều máy/nhiều container thật, `--set-static-ip` (netplan), máy ARM, và phần cài Spark.
Nếu gặp lỗi khi chạy, gửi lại đoạn log cuối của script để sửa.

## Lưu ý

- Nếu chạy nhiều vai trò trên cùng một máy thì cổng Superset (mặc định 8088) trùng cổng YARN; dùng `--port 8089` khi cài Superset.
- Các script có bước chờ (Postgres, HDFS, DataNode) nên có thể "đứng" vài phút; xem log ở `/var/log/hadoop-cluster/`.
- `HiveServer2` đôi khi mất vài chục giây để nhận phiên sau khi mở cổng; `start-hiveserver2.sh` đã tự chờ.

- Chạy script bằng `sudo`; trong Docker dùng `bash ./setup-xxx.sh` hoặc `chmod +x *.sh` nếu file mất quyền thực thi.
- File script phải xuống dòng kiểu Linux (LF). Nếu đã qua trình soạn thảo Windows: `sed -i 's/\r$//' *.sh`.
- Mật khẩu mặc định (hadoop, hive, superset, admin) chỉ để học tập; đổi bằng tham số khi dùng thật.
- Container Docker không có systemd nên mọi dịch vụ được chạy trực tiếp; sau khi `docker restart` phải chạy lại
  `start-*.sh` của máy đó (script tự ghi lại `/etc/hosts` vì Docker ghi đè file này khi khởi động lại).
- Dữ liệu HDFS và PostgreSQL nằm trong container; xoá container là mất. Muốn giữ, thêm `-v` vào `docker run`
  (sửa trong `create-container.sh`) cho `/data/hadoop` và `/var/lib/postgresql`.

## Đọc code để giải thích với giáo viên

Mọi file script đều có chú thích tiếng Việt: lệnh làm gì, ý nghĩa từng tham số và lý do chọn giá trị.
Thứ tự đọc gợi ý: `docker/Dockerfile.ubuntu-base` -> `docker/create-container.sh` -> `scripts/setup-master.sh`
-> `scripts/common.sh` và `scripts/lib/*.sh` -> `lib/hadoop-conf.sh` (ý nghĩa từng thuộc tính *.xml)
-> `setup-hiveserver2.sh` (hive-site, tez-site) -> `setup-superset.sh`, `start-*.sh`.

## Volume cho Docker: trao đổi file và giữ dữ liệu

`create-container.sh` gắn cho MỖI container hai loại volume:

| Mục đích | Cách gắn | Trên PC | Trong container |
| --- | --- | --- | --- |
| Trao đổi file PC <-> container | bind mount | `docker/../exchange/<tên máy>` (đổi bằng `--share-root`) | `/exchange` |
| Giữ dữ liệu khi xoá container | named volume Docker | `docker volume ls` (tên `<máy>-hadoop`, `<máy>-postgresql`) | `/data/hadoop` (HDFS, YARN, kho dữ liệu Hive trên HDFS); máy postgres: `/var/lib/postgresql` (metastore Hive, metadata Superset) |

- Thêm thư mục cần giữ: `--data /duong/dan` (dùng nhiều lần). Không nêu `--data` thì mặc định `/data/hadoop`; `create-cluster.sh` đặt máy postgres giữ `/var/lib/postgresql`.
- Xoá container (`docker rm -f master`) KHÔNG xoá volume. Tạo lại cùng tên (`create-container.sh master ...`) sẽ gắn lại volume cũ; chạy lại `setup-*.sh` rồi `start-*.sh` là thấy lại dữ liệu: `start-master.sh` không format lại HDFS khi `nn/current` còn, `setup-postgres.sh` tự nhận dữ liệu PostgreSQL cũ và dùng lại.
- Xoá cả cụm: `docker/remove-cluster.sh` (giữ volume) hoặc `docker/remove-cluster.sh --purge` (xoá luôn volume, MẤT dữ liệu). Thư mục `exchange` trên PC không bị xoá.
- Phần mềm cài trong `/opt` (Java, Hadoop, Hive, Superset) không nằm trong volume nên mất khi xoá container; bộ cài tải về nằm trong `scripts/downloads` (trên PC) nên cài lại rất nhanh.
- Ví dụ dùng `/exchange`: chép file CSV vào `exchange/master` trên PC, trong container master chạy `hdfs dfs -put /exchange/data.csv /user/hadoop/`.

**Đã thử:** logic nhận lại dữ liệu PostgreSQL cũ (gỡ gói, đặt lại dữ liệu, chạy lại `setup-postgres.sh`, dữ liệu còn nguyên) và danh sách tham số `docker run` (bằng lệnh `docker` giả). **Chưa thử:** chạy với Docker daemon thật, kể cả volume tên và quyền ghi trên Windows/Mac.

## Lỗi "ports are not available" khi tạo cụm

Nghĩa là một cổng mở ra PC (ví dụ 19888) đang bị chương trình khác dùng (thường là container/cụm cũ còn chạy). Cách xử lý:
1. Tìm thủ phạm: `docker ps --format '{{.Names}} {{.Ports}}' | grep 19888` rồi `docker rm -f <tên>` nếu là container cũ.
2. Hoặc dịch toàn bộ cổng PC đi một khoảng: `PORT_OFFSET=100 ./create-cluster.sh 3` (HDFS 9970, YARN 8188, JobHistory 19988, HiveServer2 10100/10102, Superset 8189, client: SSH 2322, Streamlit 8601-8610, code-server 8180).
3. Container tạo dở sẽ tự bị xoá, chạy lại lệnh được ngay. (Nếu từng chạy bản cũ của script, xoá container dở bằng `docker/remove-cluster.sh 3`.)

## Máy client (lập trình Python, Streamlit, VS Code)

Container `client` (IP 172.30.0.50) là máy để bạn **viết và chạy ứng dụng nối vào cụm**; nó KHÔNG cài Hadoop, Hive, PostgreSQL hay Superset. Nó gọi cụm bằng tên (`master`, `hiveserver2`...) vì `/etc/hosts` của nó có đủ cụm.

**Cài và bật** (trong container, user root):
```bash
docker exec -it client bash
setup-client.sh        # cài Python, .venv, gói Python, code-server, SSH, thư mục dự án (vài phút)
start-client.sh        # bật sshd và code-server (chạy lại sau mỗi lần docker restart)
```

**Setup làm gì:**
- User mặc định `ubuntu` (mật khẩu `ubuntu`, đổi bằng `--client-password`) được thêm vào nhóm `sudo` và `NOPASSWD` (gõ `sudo` không hỏi mật khẩu).
- Tạo `~/Documents/PhD/Study/2026-2027/BigData/FinalProject` (tức `/home/ubuntu/Documents/...`) và môi trường ảo `FinalProject/.venv` (mở terminal là tự kích hoạt) với: streamlit, numpy, pandas, scipy, matplotlib, seaborn, plotly, scikit-learn, pyarrow, openpyxl, requests, hdfs (WebHDFS), jupyterlab, ipykernel, PyHive (+thrift) và `setuptools<81`.
- Cài **code-server** (VS Code chạy trên máy này, mở bằng trình duyệt). Muốn dùng VS Code trên PC thì nối bằng Remote-SSH: VS Code tự cài "VS Code Server" của Microsoft vào máy này ở lần nối đầu. Bản VS Code có giao diện (`--with-vscode`) mặc định KHÔNG cài vì container không có màn hình (chưa kiểm thử).
- Chép ứng dụng mẫu vào `FinalProject/example` (xem dưới), **không tự chạy**.

**Cổng mở ra PC** (do `create-cluster.sh` đặt; cộng `PORT_OFFSET` nếu dùng):

| PC | Container | Dùng cho |
|---|---|---|
| 2222 | 22 | SSH: `ssh -p 2222 ubuntu@localhost` (không dùng 22 vì cổng 22 của PC thường đã bị chiếm) |
| 8501-8510 | 8501-8510 | ứng dụng Streamlit (mỗi cổng một ứng dụng, tối đa 10 cùng lúc) |
| 8080 | 8080 | code-server: `http://localhost:8080` (mật khẩu như user `ubuntu`) |

**Chạy ứng dụng mẫu** (trong client, user `ubuntu`):
```bash
cd ~/Documents/PhD/Study/2026-2027/BigData/FinalProject/example
./run.sh                 # chạy nền ở cổng 8501 -> trên PC: http://localhost:8501
./run.sh app.py 8502     # thêm ứng dụng ở cổng 8502
./run.sh stop 8501       # tắt
# hoặc chạy thủ công (thấy log, Ctrl+C để tắt):
source ../.venv/bin/activate && streamlit run app.py --server.port 8501 --server.address 0.0.0.0
```
Ứng dụng mẫu: trang chính có 2 tab (tạo/vẽ dữ liệu, truy vấn Hive tới `hiveserver2:10000`); trang con **Tải lên tệp** (`http://localhost:8501/Tai_len_tep`) chọn tệp trên PC, lưu vào `example/uploads` và đẩy được lên HDFS qua WebHDFS (`master:9870`). Giới hạn tải lên 2 GB (`example/.streamlit/config.toml`).

**Viết ứng dụng Python nối Hive** (trong `.venv`): `from pyhive import hive; conn = hive.Connection(host="hiveserver2", port=10000, username="hadoop", auth="NONE")`, rồi `pd.read_sql("select ...", conn)`.

Ghi chú: volume `client-ubuntu` giữ nguyên `/home/ubuntu` (dự án, `.venv`) khi xoá container. Đã kiểm thử `setup-client.sh`/`start-client.sh` trên Ubuntu 24.04 (một máy, user thử): cài `.venv` và gói, code-server trả trang đăng nhập, Streamlit chạy bằng `run.sh` (cả trang con) và tắt bằng `run.sh stop`, quyền sudo và PATH qua `sudo`; chưa kiểm thử: Docker thật (ánh xạ cổng), SSH từ PC, kết nối thật tới HiveServer2 và WebHDFS từ client, tiện ích Python trong code-server (cần mạng tới open-vsx.org), `--with-vscode`.

## Gõ thẳng tên script (PATH)

Thư mục script (`/opt/cluster-scripts` trong container) được đưa vào PATH ở **ba chỗ** để dùng được dù vào máy bằng cách nào, kể cả root:
1. `ENV PATH` trong `Dockerfile.ubuntu-base` (image dựng mới): mọi tiến trình, kể cả `docker exec TÊN lệnh`;
2. `/etc/profile.d/cluster-scripts.sh` (shell đăng nhập: ssh, `su -`) và dòng nạp nó trong `/etc/bash.bashrc` (shell tương tác không đăng nhập, như `docker exec -it TÊN bash` hay terminal VS Code). `create-container.sh` tạo hai thứ này ngay khi tạo container, nên cả image cũ cũng chạy được; `save_env` (cuối `setup-*.sh`) tạo lại bản có kiểm tra trùng;
3. `secure_path` của sudo (`/etc/sudoers.d/91-cluster-scripts`, tạo ở cuối `setup-*.sh`): `sudo` không dùng PATH của bạn nên nếu thiếu thì `sudo start-master.sh` báo "command not found".

Chỉ cần mở shell mới rồi gõ ở bất kỳ thư mục nào, ví dụ `setup-master.sh`, `start-master.sh status`. Cần script có quyền chạy (trong container đã tự `chmod +x`; trên máy thật chạy `chmod +x scripts/*.sh` một lần). Container tạo trước bản này: tạo lại (volume dữ liệu được giữ) hoặc chạy lại `setup-*.sh` để có lớp 3.
