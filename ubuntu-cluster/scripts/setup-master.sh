#!/usr/bin/env bash
# =============================================================================
# setup-master.sh - Cài đặt nút MASTER: HDFS NameNode + YARN ResourceManager + JobHistory (+ Spark client).
# Chạy trên máy Ubuntu trần đã có mạng:   sudo ./setup-master.sh [tuỳ chọn]
# Ví dụ:  sudo ./setup-master.sh --hostname master --ip 172.30.0.10 \
#                 --workers "worker1=172.30.0.11,worker2=172.30.0.12"
# =============================================================================
# set -E: trap ERR hoạt động trong hàm; -e: thoát khi lệnh lỗi; -u: dùng biến chưa đặt là lỗi;
# -o pipefail: một lệnh trong đường ống lỗi thì cả đường ống lỗi. Mục đích: lỗi nào cũng dừng ngay, không chạy tiếp ở trạng thái hỏng.
set -Eeuo pipefail

# ---- Phiên bản phần mềm (ghi đè bằng biến môi trường hoặc --java-version, --hadoop-version, ...) ----
# Cú pháp : "${BIẾN:=mặc_định}" = nếu BIẾN chưa có giá trị thì gán mặc định (cho phép ghi đè từ môi trường).
: "${JAVA_VERSION:=17}"      # Java 17 LTS: Hadoop 3.5 chạy được và là bản LTS mới nhất mà Hive 4 hỗ trợ ổn định
: "${HADOOP_VERSION:=3.5.0}" # HDFS + YARN + MapReduce
: "${SPARK_VERSION:=4.3.0}"  # Spark chạy trên YARN (chỉ cài phía client trên master)

ROLE=master      # tên hiện trong log: [master] ...
# Nạp thư viện chung (common.sh nằm cùng thư mục với script). readlink -f lấy đường dẫn thật dù chạy qua symlink.
# shellcheck source=common.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"

WITH_SPARK=1
# role_option: xử lý tham số RIÊNG của script này (parse_args gọi khi gặp tham số lạ).
# ROLE_SHIFT = số đối số đã dùng (1 cho cờ không có giá trị); trả mã 0 nếu nhận, 1 nếu không biết.
role_option() {
  case $1 in
    --no-spark)   WITH_SPARK=0; ROLE_SHIFT=1 ;;
    --with-spark) WITH_SPARK=1; ROLE_SHIFT=1 ;;
    *) return 1 ;;
  esac
}
usage() {
  cat <<EOF
Cài đặt MASTER (NameNode, ResourceManager, JobHistory, Spark client).
Cách dùng: sudo $0 [tuỳ chọn]
  --no-spark     không cài Spark (mặc định có, phiên bản $SPARK_VERSION)
EOF
  usage_common
}

# ---- Trình tự cài đặt (mỗi bước là một hàm trong lib/) ----
require_root "$@"            # cần quyền root; nếu chưa thì tự chạy lại bằng sudo
parse_args "$@"              # đọc các tham số --hostname, --ip, --workers, ...
bootstrap_os                 # cài gói nền tảng (curl, ssh, tar...) vì Ubuntu trần chưa có
resolve_self_as MASTER_HOST MASTER_IP   # xác định tên máy/IP của nút này (mặc định master / 172.30.0.10)

set_hostname; ensure_hosts; configure_network   # đặt tên máy, ghi /etc/hosts của cả cụm, kiểm tra/đặt IP
create_user "$HADOOP_USER" "$HADOOP_PASSWORD"   # user hadoop (chạy mọi daemon, không dùng root)
setup_sshd; start_sshd; setup_user_ssh "$HADOOP_USER"   # SSH server + khoá SSH cho user hadoop
install_java; install_hadoop                   # cài JDK và Hadoop vào /opt (symlink /opt/java, /opt/hadoop)
configure_hadoop                                # ghi core/hdfs/yarn/mapred-site.xml, hadoop-env.sh, workers

if [[ $WITH_SPARK == 1 ]]; then
  install_spark
  # spark-env.sh: biến môi trường cho Spark.
  #   JAVA_HOME                  JDK dùng chạy Spark;
  #   HADOOP_CONF_DIR/YARN_CONF_DIR  thư mục cấu hình Hadoop để Spark biết HDFS ở đâu và nộp job lên YARN nào.
  cat >"$SPARK_HOME/conf/spark-env.sh" <<EOF
export JAVA_HOME=$JAVA_HOME
export HADOOP_CONF_DIR=$HADOOP_CONF_DIR
export YARN_CONF_DIR=$HADOOP_CONF_DIR
EOF
  # spark-defaults.conf: giá trị mặc định khi chạy spark-submit/spark-shell (cột 1 = tên, cột 2 = giá trị).
  #   spark.master yarn                 chạy trên YARN thay vì chế độ local;
  #   spark.submit.deployMode client    driver chạy ngay trên master (thấy kết quả tại terminal, tiện học/gỡ lỗi);
  #   spark.hadoop.fs.defaultFS         HDFS mặc định (tiền tố spark.hadoop. được chuyển thành cấu hình Hadoop);
  #   spark.driver.memory 512m, spark.executor.memory 768m, spark.yarn.am.memory 512m:
  #       RAM khiêm tốn cho mỗi thành phần để vừa với container worker nhỏ (tổng mỗi executor còn cộng overhead ~10%).
  cat >"$SPARK_HOME/conf/spark-defaults.conf" <<EOF
spark.master                     yarn
spark.submit.deployMode          client
spark.hadoop.fs.defaultFS        hdfs://$MASTER_HOST:9000
spark.driver.memory              512m
spark.executor.memory            768m
spark.yarn.am.memory             512m
EOF
  # Giao quyền sở hữu thư mục Spark cho user hadoop để user này sửa/ghi log được.
  # 2>/dev/null || true: không có thư mục khớp cũng không coi là lỗi.
  chown -R "$HADOOP_USER:$HADOOP_USER" "$INSTALL_ROOT"/spark-* 2>/dev/null || true
fi

save_env   # lưu cấu hình (IP, đường dẫn, phiên bản...) vào /etc/hadoop-cluster.env để start-master.sh dùng lại
log "Xong. Bước tiếp theo:  sudo ./start-master.sh    (sau khi các worker đã cài xong)"
