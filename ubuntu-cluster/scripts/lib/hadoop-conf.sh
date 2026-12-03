# shellcheck shell=bash disable=SC2034,SC2154
# =============================================================================
# lib/hadoop-conf.sh - Ghi các file cấu hình Hadoop (*.xml, hadoop-env.sh, workers),
# dùng chung cho mọi nút có Hadoop (master, worker, hiveserver2).
#
# LƯU Ý khi đọc các heredoc bên dưới:
#  - Mỗi dòng "tên=giá trị" sẽ thành một <property> trong file XML (hàm write_xml).
#  - Dòng bắt đầu bằng # là CHÚ THÍCH, write_xml bỏ qua nên không lọt vào file XML.
#  - Heredoc không có dấu nháy (<<EOF) nên bash thay thế biến; vì vậy trong chú thích
#    KHÔNG dùng ký hiệu đô-la hay dấu huyền.
# =============================================================================

# xml_escape: thoát 3 ký tự đặc biệt của XML (& < >) để giá trị chứa chúng không làm hỏng file.
xml_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# write_xml FILE <<< "tên=giá trị": đọc từng dòng từ stdin, mỗi dòng một thuộc tính (property).
#   n=${line%%=*}  phần trước dấu '=' đầu tiên = tên; v=${line#*=}  phần sau = giá trị
#   (nên giá trị được phép chứa thêm dấu '=').
write_xml() {
  local out=$1 line n v
  {
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<configuration>'
    while IFS= read -r line; do
      [[ -z ${line// } || $line == \#* ]] && continue
      n=${line%%=*}; v=${line#*=}
      printf '  <property>\n    <name>%s</name>\n    <value>%s</value>\n  </property>\n' "$n" "$(xml_escape <<<"$v")"
    done
    echo '</configuration>'
  } >"$out"
}

# make_dirs: tạo các thư mục dữ liệu/log và giao quyền cho user hadoop.
#   nn=NameNode metadata, dn=DataNode blocks, nm-local/nm-logs=thư mục tạm và log container của NodeManager,
#   tmp=hadoop.tmp.dir, pids=file PID của daemon.   chown -R: đổi chủ toàn bộ cây thư mục.
make_dirs() {
  mkdir -p "$DATA_ROOT"/{nn,dn,nm-local,nm-logs,tmp,pids} "$LOG_ROOT"/{hadoop,hive,superset}
  chown -R "$HADOOP_USER:$HADOOP_USER" "$DATA_ROOT" "$LOG_ROOT" 2>/dev/null || true
}

# java_opens: in các cờ JVM --add-opens để Hadoop/Hive/Tez chạy được trên Java 17.
# Từ Java 16-17, JDK ĐÓNG (đóng gói kín) các gói nội bộ; code cũ dùng reflection để truy cập chúng sẽ lỗi
# "InaccessibleObjectException". Cờ  --add-opens=java.base/<gói>=ALL-UNNAMED  mở gói <gói> của module
# java.base cho mọi mã không thuộc module (ALL-UNNAMED = classpath thông thường).
# Danh sách gói là những gói mà Hadoop/Hive/Tez cần dùng thực tế.
java_opens() {
  local m out=""
  for m in java.lang java.util java.util.concurrent java.lang.reflect java.io java.net java.nio \
           java.lang.invoke java.text java.math java.util.regex sun.nio.ch sun.security.action; do
    out+="${out:+ }--add-opens=java.base/$m=ALL-UNNAMED"
  done
  printf '%s' "$out"
}

configure_hadoop() {
  local c=$HADOOP_CONF_DIR nw repl opens
  nw=$(worker_count)
  # Số bản sao khối HDFS: 2 nếu có từ 2 worker trở lên, ngược lại 1. Không đặt cao hơn số DataNode
  # (khối sẽ luôn "thiếu bản sao"); 2 là đủ để chịu được mất một nút mà vẫn tiết kiệm ổ đĩa (mặc định chuẩn là 3).
  repl=$(( nw >= 2 ? 2 : 1 ))
  make_dirs
  opens=$(java_opens)

  # ---------------------------------------------------------------------------
  # hadoop-env.sh: biến môi trường cho mọi daemon Hadoop (dạng script shell, không phải XML).
  # Ghi trong khối có đánh dấu để chạy lại không bị nhân đôi.
  #   JAVA_HOME        JDK mà Hadoop dùng (bắt buộc, vì daemon chạy qua SSH không kế thừa biến môi trường).
  #   HADOOP_LOG_DIR   nơi ghi log daemon (gom về LOG_ROOT cho dễ tìm).
  #   HADOOP_PID_DIR   nơi lưu file PID; mặc định là /tmp có thể bị dọn nên chuyển sang thư mục bền.
  #   HADOOP_OPTS      thêm cờ JVM --add-opens (xem java_opens) vào mọi daemon và lệnh client.
  # ---------------------------------------------------------------------------
  replace_block "$c/hadoop-env.sh" hadoop-cluster "$(cat <<EOF
export JAVA_HOME=$JAVA_HOME
export HADOOP_LOG_DIR=$LOG_ROOT/hadoop
export HADOOP_PID_DIR=$DATA_ROOT/pids
export HADOOP_OPTS="\$HADOOP_OPTS $opens"
EOF
)"

  # ---------------------------------------------------------------------------
  # core-site.xml: cấu hình lõi dùng chung cho HDFS/YARN/MapReduce.
  # ---------------------------------------------------------------------------
  write_xml "$c/core-site.xml" <<EOF
# fs.defaultFS: địa chỉ hệ tệp mặc định = NameNode của HDFS. Mọi đường dẫn không ghi rõ (vd. /user/hive)
#   sẽ hiểu là nằm trên HDFS này. Cổng 9000 là cổng RPC quen dùng của NameNode.
fs.defaultFS=hdfs://$MASTER_HOST:9000
# hadoop.tmp.dir: thư mục tạm gốc của Hadoop; đặt vào DATA_ROOT (ổ dữ liệu) thay vì /tmp để không mất khi dọn /tmp.
hadoop.tmp.dir=$DATA_ROOT/tmp
# hadoop.http.staticuser.user: user được coi là người xem khi vào giao diện web (mặc định dr.who không có quyền);
#   đặt thành hadoop để duyệt được file trong giao diện web HDFS.
hadoop.http.staticuser.user=$HADOOP_USER
# hadoop.proxyuser.<user>.hosts/groups: cho phép user hadoop "mạo danh" (proxy) người dùng khác từ bất kỳ máy
#   (hosts=*) và nhóm nào (groups=*). HiveServer2 cần quyền này để thực thi truy vấn thay mặt người dùng kết nối.
#   Giá trị * hợp lý cho cụm học tập/nội bộ; môi trường thật nên giới hạn theo danh sách máy.
hadoop.proxyuser.$HADOOP_USER.hosts=*
hadoop.proxyuser.$HADOOP_USER.groups=*
EOF

  # ---------------------------------------------------------------------------
  # hdfs-site.xml: cấu hình HDFS (NameNode quản lý metadata, DataNode lưu khối dữ liệu).
  # ---------------------------------------------------------------------------
  write_xml "$c/hdfs-site.xml" <<EOF
# dfs.replication: số bản sao của mỗi khối dữ liệu (xem giải thích ở biến repl phía trên).
dfs.replication=$repl
# dfs.namenode.name.dir: nơi NameNode lưu metadata (cây thư mục, danh sách khối). Là dữ liệu QUAN TRỌNG NHẤT,
#   mất là mất toàn bộ HDFS. Tiền tố file:// cho biết đây là thư mục của hệ tệp cục bộ.
dfs.namenode.name.dir=file://$DATA_ROOT/nn
# dfs.datanode.data.dir: nơi DataNode lưu các khối dữ liệu thật trên đĩa của worker.
dfs.datanode.data.dir=file://$DATA_ROOT/dn
# dfs.namenode.rpc-bind-host: NameNode lắng nghe trên mọi card mạng (0.0.0.0) thay vì chỉ IP đứng sau tên master;
#   cần khi truy cập qua nhiều địa chỉ (mạng nội bộ, localhost, cổng ánh xạ ra ngoài).
dfs.namenode.rpc-bind-host=0.0.0.0
# dfs.namenode.http-address: giao diện web của NameNode, cổng 9870 (mặc định của Hadoop 3), mở cho mọi địa chỉ.
dfs.namenode.http-address=0.0.0.0:9870
# dfs.datanode.use.datanode.hostname / dfs.client.use.datanode.hostname: DataNode/client liên lạc bằng TÊN máy
#   thay vì IP. Trong mạng Docker/NAT, IP mà NameNode thấy có thể không truy cập được từ máy khách; tên máy (đã có
#   trong /etc/hosts) thì luôn phân giải đúng.
dfs.datanode.use.datanode.hostname=true
dfs.client.use.datanode.hostname=true
# dfs.namenode.datanode.registration.ip-hostname-check: tắt việc NameNode kiểm tra DataNode đăng ký có tên khớp
#   phân giải ngược của IP (reverse DNS). Mạng nội bộ không có DNS ngược sẽ bị từ chối đăng ký nếu bật kiểm tra.
dfs.namenode.datanode.registration.ip-hostname-check=false
EOF

  # ---------------------------------------------------------------------------
  # yarn-site.xml: cấu hình YARN (ResourceManager cấp phát tài nguyên, NodeManager chạy container).
  # ---------------------------------------------------------------------------
  write_xml "$c/yarn-site.xml" <<EOF
# yarn.resourcemanager.hostname: máy chạy ResourceManager (đặt cùng master); các cổng khác lấy theo tên này.
yarn.resourcemanager.hostname=$MASTER_HOST
yarn.resourcemanager.bind-host=0.0.0.0
# yarn.resourcemanager.webapp.address: giao diện web YARN, cổng 8088 (mặc định), mở cho mọi địa chỉ.
yarn.resourcemanager.webapp.address=0.0.0.0:8088
# yarn.nodemanager.aux-services: dịch vụ phụ chạy trong NodeManager. mapreduce_shuffle là bắt buộc để MapReduce
#   chuyển dữ liệu trung gian từ các map sang các reduce.
yarn.nodemanager.aux-services=mapreduce_shuffle
# yarn.nodemanager.env-whitelist: các biến môi trường được truyền từ NodeManager vào container ứng dụng.
#   Thêm HADOOP_MAPRED_HOME để job MapReduce tìm được thư viện của nó (thiếu sẽ lỗi "Could not find or load main class").
yarn.nodemanager.env-whitelist=JAVA_HOME,HADOOP_COMMON_HOME,HADOOP_HDFS_HOME,HADOOP_CONF_DIR,CLASSPATH_PREPEND_DISTCACHE,HADOOP_YARN_HOME,HADOOP_HOME,PATH,LANG,TZ,HADOOP_MAPRED_HOME
# yarn.nodemanager.resource.memory-mb / cpu-vcores: tổng RAM và số lõi mà MỖI worker giao cho YARN để chạy container
#   (giá trị tham số --yarn-mem/--yarn-vcores; để lại phần RAM cho hệ điều hành và DataNode).
yarn.nodemanager.resource.memory-mb=$YARN_MEM_MB
yarn.nodemanager.resource.cpu-vcores=$YARN_VCORES
# yarn.scheduler.minimum-allocation-mb: lượng RAM nhỏ nhất cho một container (256 MB; mặc định 1024 quá lớn cho cụm nhỏ).
yarn.scheduler.minimum-allocation-mb=256
# yarn.scheduler.maximum-allocation-mb: lớn nhất cho một container = toàn bộ RAM của một nút (không thể xin nhiều hơn).
yarn.scheduler.maximum-allocation-mb=$YARN_MEM_MB
# pmem-check / vmem-check: YARN thường giết container dùng bộ nhớ vật lý/ảo vượt mức đăng ký. Trên cụm học tập/Java 17
#   bộ nhớ ảo tính theo cách khác nên hay bị giết oan => tắt hai kiểm tra này (false).
yarn.nodemanager.pmem-check-enabled=false
yarn.nodemanager.vmem-check-enabled=false
# yarn.nodemanager.local-dirs / log-dirs: thư mục làm việc tạm và log của các container trên mỗi worker.
yarn.nodemanager.local-dirs=$DATA_ROOT/nm-local
yarn.nodemanager.log-dirs=$DATA_ROOT/nm-logs
# yarn.log-aggregation-enable: gom log container về HDFS khi job kết thúc, để xem được qua JobHistory sau khi container đã bị xoá.
yarn.log-aggregation-enable=true
# yarn.log.server.url: địa chỉ JobHistory Server (cổng 19888) mà giao diện YARN dẫn tới khi bấm xem log.
yarn.log.server.url=http://$MASTER_HOST:19888/jobhistory/logs
EOF

  # ---------------------------------------------------------------------------
  # mapred-site.xml: cấu hình MapReduce.
  # ---------------------------------------------------------------------------
  write_xml "$c/mapred-site.xml" <<EOF
# mapreduce.framework.name: chạy MapReduce trên YARN (giá trị mặc định "local" chỉ chạy trong một tiến trình).
mapreduce.framework.name=yarn
# mapreduce.jobhistory.address / webapp.address: RPC (10020) và giao diện web (19888) của JobHistory Server,
#   nơi xem lịch sử các job đã chạy xong.
mapreduce.jobhistory.address=$MASTER_HOST:10020
mapreduce.jobhistory.webapp.address=0.0.0.0:19888
# *.env=HADOOP_MAPRED_HOME=...: cho ApplicationMaster, map và reduce biết thư mục cài MapReduce (nếu thiếu, job lỗi
#   "Could not find or load main class org.apache.hadoop.mapreduce.v2.app.MRAppMaster").
yarn.app.mapreduce.am.env=HADOOP_MAPRED_HOME=$HADOOP_HOME
mapreduce.map.env=HADOOP_MAPRED_HOME=$HADOOP_HOME
mapreduce.reduce.env=HADOOP_MAPRED_HOME=$HADOOP_HOME
# mapreduce.application.classpath: classpath của container ứng dụng - trỏ tới các jar MapReduce.
mapreduce.application.classpath=$HADOOP_HOME/share/hadoop/mapreduce/*:$HADOOP_HOME/share/hadoop/mapreduce/lib/*
# Bộ nhớ cho từng loại container (MB): ApplicationMaster 512, map 512, reduce 1024 (reduce nặng hơn nên gấp đôi).
#   Đặt nhỏ vì mỗi nút chỉ có vài GB; phải nằm trong khoảng minimum..maximum-allocation của YARN.
yarn.app.mapreduce.am.resource.mb=512
mapreduce.map.memory.mb=512
mapreduce.reduce.memory.mb=1024
EOF

  # ---------------------------------------------------------------------------
  # capacity-scheduler.xml: bộ lập lịch YARN (Capacity Scheduler) ở dạng tối giản - chỉ một hàng đợi.
  # ---------------------------------------------------------------------------
  write_xml "$c/capacity-scheduler.xml" <<EOF
# Chỉ một hàng đợi tên "default" nhận 100% tài nguyên (capacity) và được phép dùng tối đa 100% (maximum-capacity).
yarn.scheduler.capacity.root.queues=default
yarn.scheduler.capacity.root.default.capacity=100
yarn.scheduler.capacity.root.default.maximum-capacity=100
# user-limit-factor=1: một người dùng được chiếm tối đa 1 lần phần của hàng đợi (tức toàn bộ khi chỉ có một hàng đợi).
yarn.scheduler.capacity.root.default.user-limit-factor=1
yarn.scheduler.capacity.root.default.state=RUNNING
# maximum-am-resource-percent: tỉ lệ tài nguyên tối đa dành cho ApplicationMaster. Mặc định 0.1 (10%) trên cụm nhỏ
#   không đủ chỗ cho cả AM nên job treo ở trạng thái ACCEPTED; nâng lên 0.5.
yarn.scheduler.capacity.maximum-am-resource-percent=0.5
# DefaultResourceCalculator: chỉ tính RAM khi cấp phát (đơn giản; DominantResource còn tính cả CPU).
yarn.scheduler.capacity.resource-calculator=org.apache.hadoop.yarn.util.resource.DefaultResourceCalculator
EOF

  # File workers: danh sách máy chạy DataNode + NodeManager (mỗi tên một dòng); start-dfs.sh/start-yarn.sh đọc file này.
  worker_names >"$c/workers"
  chown -R "$HADOOP_USER:$HADOOP_USER" "$INSTALL_ROOT"/hadoop-* 2>/dev/null || true
  log "Đã ghi cấu hình Hadoop vào $c (replication=$repl)"
}
