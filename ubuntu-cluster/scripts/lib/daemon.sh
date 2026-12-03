# shellcheck shell=bash disable=SC2034,SC2154
# =============================================================================
# lib/daemon.sh - Khởi chạy/dừng/kiểm tra daemon (dùng trong các script start-*.sh).
# Không dùng systemd (container không có) nên tự quản lý tiến trình bằng pgrep/pkill.
# =============================================================================

# prepare_start: việc cần làm ở MỖI lần khởi động: ghi lại /etc/hosts (Docker ghi đè khi container restart),
# bật sshd, tạo lại thư mục dữ liệu/log (phòng bị mất sau khi gắn volume mới).
prepare_start() {
  ensure_hosts; start_sshd; make_dirs
}

# hadoop_daemon start|stop LỆNH(hdfs|yarn|mapred) TÊN REGEX_TIẾN_TRÌNH
#   Dùng `<lệnh> --daemon start|stop <tên>` của Hadoop 3: chạy daemon nền, tự quản lý file PID.
#   REGEX_TIẾN_TRÌNH (vd. tên lớp Java) để biết daemon đã chạy chưa, tránh khởi động trùng.
#   Chạy bằng user hadoop (run_as), không chạy bằng root.
hadoop_daemon() {
  local act=$1 cmd=$2 name=$3 re=$4
  if [[ $act == stop ]]; then
    if is_running "$re"; then log "Dừng $name"; run_as "$HADOOP_USER" "$cmd --daemon stop $name"; else log "$name không chạy"; fi
  elif is_running "$re"; then log "$name đã chạy sẵn"
  else log "Khởi động $name"; run_as "$HADOOP_USER" "$cmd --daemon start $name"; fi
}

# stop_proc REGEX TÊN: dừng tiến trình một cách "lịch sự" trước, "cưỡng bức" sau.
#   pkill -f REGEX   gửi SIGTERM (15) - yêu cầu tiến trình tự dọn dẹp rồi thoát (Java chạy shutdown hook);
#   chờ tối đa 60 giây (30 lần x 2 giây);
#   pkill -9         SIGKILL - giết ngay, chỉ dùng khi tiến trình không chịu thoát.
stop_proc() {
  local re=$1 name=$2 i
  if ! is_running "$re"; then log "$name không chạy"; return 0; fi
  log "Dừng $name"; pkill -f "$re" || true
  for ((i = 0; i < 30; i++)); do is_running "$re" || return 0; sleep 2; done
  warn "$name không tự thoát, dùng kill -9"; pkill -9 -f "$re" || true; sleep 1
}

# proc_status TÊN REGEX: in một dòng "ĐANG CHẠY" (xanh) hoặc "DỪNG" (đỏ). %-20s = căn trái, rộng 20 ký tự.
proc_status() { if is_running "$2"; then printf '  %-20s \033[1;32mĐANG CHẠY\033[0m\n' "$1"; else printf '  %-20s \033[1;31mDỪNG\033[0m\n' "$1"; fi; }

# hdfs_live_datanodes: in số DataNode đang sống (0/rỗng nếu chưa kết nối được NameNode).
#   `hdfs dfsadmin -report` liệt kê tình trạng cụm, có dòng "Live datanodes (N):";
#   sed -nE ... lấy ra số N; `head -1` chỉ lấy lần đầu (báo cáo còn có dòng tương tự theo từng nút).
hdfs_live_datanodes() {
  run_as "$HADOOP_USER" "hdfs dfsadmin -report 2>/dev/null | sed -nE 's/^Live datanodes \(([0-9]+)\).*/\1/p' | head -1" || true
}
