# shellcheck shell=bash disable=SC2034,SC2154
# =============================================================================
# lib/network.sh - Tên máy, địa chỉ IP, /etc/hosts và IP tĩnh (netplan).
# Vì sao cần /etc/hosts: các daemon Hadoop nói chuyện với nhau bằng TÊN máy (master, worker1...),
# nên mỗi nút phải biết tên -> IP của mọi nút khác. Không dựng DNS riêng cho cụm nhỏ mà ghi thẳng vào file hosts.
# =============================================================================

# current_ip: in IP hiện tại của máy.
#  Cách 1: `ip -4 route get 1.1.1.1` cho biết hệ thống sẽ dùng địa chỉ nguồn (src) nào để ra Internet;
#          awk duyệt các trường, thấy chữ "src" thì in trường kế tiếp (chính là IP) rồi dừng.
#          -4 = chỉ IPv4; 1.1.1.1 chỉ là đích để hỏi đường đi, KHÔNG gửi gói tin nào.
#  Cách 2 (dự phòng, vd. máy không có đường ra ngoài): `hostname -I` liệt kê các IP, lấy cái đầu.
#  `|| true`: lỗi ở đây không được làm script dừng (do set -e).
current_ip() {
  local ip
  ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}') || true
  [[ -n $ip ]] || ip=$(hostname -I 2>/dev/null | awk '{print $1}') || true
  printf '%s' "$ip"
}

# in_container: trả 0 nếu đang chạy trong container.
#  /.dockerenv do Docker tạo; còn lại tìm từ khoá trong cgroup của tiến trình số 1
#  (docker, containerd, kubepods = Kubernetes, lxc). grep -q = im lặng; -a = coi file là văn bản; -E = regex mở rộng.
in_container() {
  [[ -f /.dockerenv ]] || grep -qaE 'docker|containerd|kubepods|lxc' /proc/1/cgroup 2>/dev/null
}

# lookup_ip TÊN -> in IP nếu TÊN có trong bản đồ cụm (master/postgres/hive/superset/client/workers/extra-hosts).
# Cũng tra ngược: nếu đối số là một IP thì in ra tên tương ứng.
lookup_ip() {
  local n=$1 pair
  case $n in
    "$MASTER_HOST") echo "$MASTER_IP"; return ;;
    "$POSTGRES_HOST") echo "$POSTGRES_IP"; return ;;
    "$HIVE_HOST") echo "$HIVE_IP"; return ;;
    "$SUPERSET_HOST") echo "$SUPERSET_IP"; return ;;
    "$CLIENT_HOST") echo "$CLIENT_IP"; return ;;
  esac
  local IFS=','          # tách WORKERS/EXTRA_HOSTS theo dấu phẩy khi duyệt bằng `for pair in`
  for pair in $WORKERS $EXTRA_HOSTS; do
    [[ ${pair%%=*} == "$n" ]] && { echo "${pair#*=}"; return; }   # ${pair%%=*} = phần trước dấu '=' đầu tiên
    [[ ${pair#*=} == "$n" ]] && { echo "${pair%%=*}"; return; }   # ${pair#*=}  = phần sau dấu '='
  done
  return 0
}

# resolve_self_as BIẾN_TÊN BIẾN_IP : dùng cho vai trò đơn (master, postgres, hive, superset, client).
# NODE_HOSTNAME/NODE_IP lấy từ --hostname/--ip; nếu không có thì dùng mặc định của vai trò.
# `local -n` = tham chiếu tên (nameref): _h và _i là "bí danh" tới BIẾN_TÊN và BIẾN_IP do người gọi truyền vào,
# nên gán vào _h/_i là gán thẳng vào biến thật (vd. MASTER_HOST/MASTER_IP).
resolve_self_as() {
  local -n _h=$1 _i=$2
  NODE_HOSTNAME=${NODE_HOSTNAME:-$_h}; _h=$NODE_HOSTNAME
  NODE_IP=${NODE_IP:-$_i};             _i=$NODE_IP
}

# resolve_worker: vai trò worker; mặc định lấy worker đầu tiên trong danh sách WORKERS.
# IP lấy theo thứ tự: --ip > tra trong WORKERS > IP hiện tại của máy.
resolve_worker() {
  local first=${WORKERS%%,*}                       # phần tử đầu "tên=ip"
  NODE_HOSTNAME=${NODE_HOSTNAME:-${first%%=*}}
  if [[ -z ${NODE_IP:-} ]]; then
    NODE_IP=$(lookup_ip "$NODE_HOSTNAME")
    [[ -n $NODE_IP ]] || NODE_IP=$(current_ip)
  fi
  # Bảo đảm worker này có mặt (đúng IP) trong danh sách WORKERS: thay phần tử trùng tên, nếu chưa có thì thêm vào cuối.
  local out="" pair seen=0 IFS=','
  for pair in $WORKERS; do
    if [[ ${pair%%=*} == "$NODE_HOSTNAME" ]]; then pair="$NODE_HOSTNAME=$NODE_IP"; seen=1; fi
    out+="${out:+,}$pair"                          # ${out:+,} = thêm dấu phẩy chỉ khi out đã có nội dung
  done
  ((seen)) || out+="${out:+,}$NODE_HOSTNAME=$NODE_IP"
  WORKERS=$out
}

# worker_names: in mỗi tên worker một dòng (dùng để ghi file `workers` của Hadoop).
worker_names() { local pair IFS=','; for pair in $WORKERS; do echo "${pair%%=*}"; done; }
# worker_count: đếm số worker. grep -c . đếm số dòng không rỗng; `|| true` vì grep trả mã 1 khi đếm ra 0.
worker_count() { worker_names | grep -c . || true; }

# cluster_hosts_lines: in các dòng "IP tên" cần có trong /etc/hosts (nút hiện tại, master, workers,
# postgres, hiveserver2, superset, client, extra-hosts).
cluster_hosts_lines() {
  local pair IFS=','
  [[ -n ${NODE_IP:-} && -n ${NODE_HOSTNAME:-} ]] && echo "$NODE_IP $NODE_HOSTNAME"
  echo "$MASTER_IP $MASTER_HOST"
  for pair in $WORKERS;     do [[ -n $pair ]] && echo "${pair#*=} ${pair%%=*}"; done   # "tên=ip" -> "ip tên"
  echo "$POSTGRES_IP $POSTGRES_HOST"
  echo "$HIVE_IP $HIVE_HOST"
  echo "$SUPERSET_IP $SUPERSET_HOST"
  echo "$CLIENT_IP $CLIENT_HOST"
  for pair in $EXTRA_HOSTS; do [[ -n $pair ]] && echo "${pair%%=*} ${pair#*=}"; done   # extra-hosts đã ở dạng "ip=tên"
}

# replace_block FILE TAG NỘI_DUNG: ghi/thay thế một KHỐI có đánh dấu trong file.
#  Khối nằm giữa hai dòng "# BEGIN tag" và "# END tag". Chạy lại nhiều lần chỉ thay khối đó,
#  không nhân đôi và không đụng phần còn lại của file (idempotent).
#  - awk: bỏ mọi dòng từ BEGIN đến END (skip=1), giữ phần còn lại; kết quả ghi vào file tạm.
#  - Cuối cùng ghi lại bằng `cat tmp > file` (GHI TẠI CHỖ, giữ nguyên inode). KHÔNG dùng `mv`/`sed -i`
#    vì trong container Docker, /etc/hosts là file bị bind-mount: đổi inode sẽ báo "Device or resource busy".
replace_block() { # file tag nội_dung
  local file=$1 tag=$2 content=$3 tmp
  tmp=$(mktemp)
  [[ -f $file ]] && awk -v b="# BEGIN $tag" -v e="# END $tag" \
      '$0==b{skip=1;next} $0==e{skip=0;next} !skip' "$file" >"$tmp"
  printf '# BEGIN %s\n%s\n# END %s\n' "$tag" "$content" "$tag" >>"$tmp"
  cat "$tmp" >"$file"; rm -f "$tmp"
}

# ensure_hosts: ghi ánh xạ cả cụm vào /etc/hosts. awk '!seen[$0]++' loại các dòng trùng nhưng giữ thứ tự.
# Được gọi lại ở mỗi lần start-* vì Docker ghi đè /etc/hosts mỗi khi container khởi động lại.
ensure_hosts() {
  replace_block "$HOSTS_FILE" hadoop-cluster "$(cluster_hosts_lines | awk '!seen[$0]++')"
  log "Đã cập nhật $HOSTS_FILE"
}

# set_hostname: đặt tên máy = NODE_HOSTNAME. Lệnh `hostname TÊN` đổi tên đang chạy; ghi thêm /etc/hostname
# để giữ sau khi khởi động lại. Trong container thường không đổi được -> chỉ cảnh báo (cần `docker run --hostname`).
set_hostname() {
  [[ -n ${NODE_HOSTNAME:-} ]] || return 0
  if [[ "$(hostname)" != "$NODE_HOSTNAME" ]]; then
    if hostname "$NODE_HOSTNAME" 2>/dev/null; then
      echo "$NODE_HOSTNAME" >/etc/hostname 2>/dev/null || true
      log "Đặt tên máy: $NODE_HOSTNAME"
    else
      warn "Không đổi được tên máy thành $NODE_HOSTNAME (container: hãy tạo container với --hostname $NODE_HOSTNAME)."
    fi
  fi
}

# configure_network: đặt IP.
#  - Trong container: Docker cấp IP (do `docker run --ip`), script chỉ kiểm tra và cảnh báo nếu lệch.
#  - Trên máy thật: chỉ đặt IP tĩnh khi có --set-static-ip (tránh làm mất kết nối ngoài ý muốn);
#    ghi một file netplan riêng rồi `netplan apply`.
configure_network() {
  local cur; cur=$(current_ip)
  if in_container; then
    [[ -z ${NODE_IP:-} || $cur == "$NODE_IP" ]] || \
      warn "Container có IP $cur, khác $NODE_IP yêu cầu. IP do Docker cấp: hãy tạo lại container với --ip $NODE_IP."
    return 0
  fi
  [[ ${SET_STATIC_IP:-0} == 1 ]] || { [[ -z ${NODE_IP:-} || $cur == "$NODE_IP" ]] || \
      warn "IP hiện tại $cur khác $NODE_IP; thêm --set-static-ip để đặt IP tĩnh bằng netplan."; return 0; }
  command -v netplan >/dev/null 2>&1 || die "Không có netplan; hãy tự đặt IP $NODE_IP/$NET_PREFIX."
  # Tự dò card mạng và gateway từ tuyến mặc định: dòng "default via <gw> dev <iface> ..."
  local iface=${NET_IFACE:-$(ip -4 route show default | awk '{print $5; exit}')}
  local gw=${NET_GATEWAY:-$(ip -4 route show default | awk '{print $3; exit}')}
  [[ -n $iface && -n $gw ]] || die "Không xác định được --iface/--gateway."
  local dns; dns=$(sed 's/,/, /g' <<<"$NET_DNS")     # "a,b" -> "a, b" cho đúng cú pháp YAML dạng danh sách
  # Tên 60-... để được xử lý sau các file netplan mặc định (số lớn hơn thắng khi trùng cấu hình).
  local f=/etc/netplan/60-hadoop-cluster.yaml
  # Giải thích file netplan:
  #   version: 2        phiên bản cú pháp netplan
  #   dhcp4: false      tắt xin IP tự động, dùng IP tĩnh
  #   addresses         IP/độ dài tiền tố của máy này
  #   routes: default   đường đi mặc định qua gateway (ra Internet/mạng khác)
  #   nameservers       máy chủ DNS
  cat >"$f" <<EOF
network:
  version: 2
  ethernets:
    $iface:
      dhcp4: false
      addresses: [$NODE_IP/$NET_PREFIX]
      routes:
        - to: default
          via: $gw
      nameservers:
        addresses: [$dns]
EOF
  chmod 600 "$f"          # netplan cảnh báo nếu file cấu hình mạng cho phép người khác đọc
  log "Áp dụng IP tĩnh $NODE_IP/$NET_PREFIX trên $iface (gateway $gw)"
  netplan apply
}
