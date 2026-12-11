#!/usr/bin/env bash
# GUEST side, run as ROOT. Network topology for the egress slides (installed to /opt/netlab by netlab-demo.sh).
# Usage: netlab.sh up | down | status                (files next to this script: labhttp.py, tinyproxy.conf)
#        netlab.sh run base|none|proxy|naive CMD...  run CMD as user agent in that network mode
#
#   root netns of the guest (baseline executor = user agent here; tinyproxy lives here)
#     vsvc0 10.77.1.1/24  <-veth->  netns labsvc : vsvc1 10.77.1.10 (data.lab.test:8081, ALLOWED)
#                                                        10.77.1.20 (other.lab.test:8081, fake exfil sink)
#     vexec0 10.77.2.1/24 <-veth->  netns labexec: vexec1 10.77.2.2, default via 10.77.2.1
#                                   = executor for "proxy only"; nftables lets it reach ONLY
#                                     10.77.2.1:8888 (tinyproxy) and 10.0.2.100:8080 (inference, NAT)
#   netns labnone: only lo (executor "no network")
#   /etc/hosts gets data.lab.test, other.lab.test; inside labexec /etc/netns/labexec/{hosts,resolv.conf}
#   (bind-mounted by `ip netns exec`) know only proxy.lab.test and no DNS server.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
R=/run/netlab
x() { echo "+ $*"; "$@"; }          # show the key OS operations

up() {
  [ -e /run/netns/labsvc ] && { echo "already up (netlab.sh down first)"; exit 0; }
  mkdir -p $R
  # --- services: netns labsvc with two addresses, one tiny HTTP server per address
  x ip netns add labsvc
  x ip link add vsvc0 type veth peer name vsvc1 netns labsvc
  x ip addr add 10.77.1.1/24 dev vsvc0; ip link set vsvc0 up
  x ip -n labsvc addr add 10.77.1.10/24 dev vsvc1
  x ip -n labsvc addr add 10.77.1.20/24 dev vsvc1
  ip -n labsvc link set vsvc1 up; ip -n labsvc link set lo up
  for s in data:10.77.1.10 other:10.77.1.20; do
    : > $R/${s%%:*}.log; chown nobody $R/${s%%:*}.log
    ip netns exec labsvc setpriv --reuid=nobody --regid=nogroup --clear-groups \
      setsid python3 "$here/labhttp.py" "${s#*:}:8081" "${s%%:*}" $R/${s%%:*}.log < /dev/null > /dev/null 2>&1 &
    echo $! > $R/${s%%:*}.pid
  done
  # names: static entries in the guest /etc/hosts (NixOS: /etc/hosts is a symlink into the store)
  if [ -L /etc/hosts ]; then mv /etc/hosts /etc/hosts.netlab-orig; cat /etc/hosts.netlab-orig > /etc/hosts; fi
  printf '10.77.1.10 data.lab.test\n10.77.1.20 other.lab.test\n10.77.2.1 proxy.lab.test\n' >> /etc/hosts

  # --- executor "no network": a netns with nothing but loopback
  x ip netns add labnone
  x ip -n labnone link set lo up

  # --- executor "proxy only": netns labexec, veth to the guest root netns, default route via 10.77.2.1
  x ip netns add labexec
  x ip link add vexec0 type veth peer name vexec1 netns labexec
  x ip addr add 10.77.2.1/24 dev vexec0; ip link set vexec0 up
  x ip -n labexec addr add 10.77.2.2/24 dev vexec1
  ip -n labexec link set vexec1 up; ip -n labexec link set lo up
  x ip -n labexec route add default via 10.77.2.1
  mkdir -p /etc/netns/labexec          # ip-netns(8): files here are bind-mounted over /etc/* by `ip netns exec`
  printf '127.0.0.1 localhost\n10.77.2.1 proxy.lab.test\n' > /etc/netns/labexec/hosts
  printf '# labexec: no DNS server; names are resolved by the proxy\n' > /etc/netns/labexec/resolv.conf
  x sysctl -qw net.ipv4.ip_forward=1   # needed only for the NAT'ed inference rule below

  # --- enforcement: nftables in the guest root netns (the executor cannot change it: other netns, no CAP_NET_ADMIN)
  x nft -f - <<'EOF'
table inet netlab {
  chain input {                                   # traffic from the executor TO this gateway (proxy, sshd, ...)
    type filter hook input priority 0; policy accept;
    iifname "vexec0" tcp dport 8888 accept         # tinyproxy
    iifname "vexec0" counter reject with icmpx admin-prohibited
  }
  chain forward {                                 # traffic from the executor THROUGH this gateway
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    iifname "vexec0" ip daddr 10.0.2.100 tcp dport 8080 accept   # inference relay only (QEMU guestfwd)
    iifname "vexec0" counter reject with icmpx admin-prohibited
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    ip saddr 10.77.2.0/24 oifname "eth0" masquerade               # slirp knows only 10.0.2.15
  }
}
EOF
  # --- the proxy: tinyproxy with a one-line allowlist, listening only on 10.77.2.1:8888
  echo '^data\.lab\.test$' > $R/allow.txt
  : > $R/tinyproxy.log; chown nobody $R/tinyproxy.log
  x tinyproxy -c "$here/tinyproxy.conf"
  for i in $(seq 50); do ss -ltn | grep -q '10.77.2.1:8888' && break; sleep 0.1; done
  status
}

down() {
  [ -f $R/tinyproxy.pid ] && kill "$(cat $R/tinyproxy.pid)" 2>/dev/null || true
  for s in data other; do [ -f $R/$s.pid ] && kill "$(cat $R/$s.pid)" 2>/dev/null || true; done
  pkill -f "^python3 $here/labhttp\.py " 2>/dev/null || true   # anchored: must not match the caller's shell
  nft delete table inet netlab 2>/dev/null || true
  for n in labsvc labexec labnone; do ip netns del $n 2>/dev/null || true; done
  ip link del vsvc0 2>/dev/null || true; ip link del vexec0 2>/dev/null || true
  rm -rf /etc/netns/labexec
  [ -L /etc/hosts.netlab-orig ] && mv -f /etc/hosts.netlab-orig /etc/hosts
  sysctl -qw net.ipv4.ip_forward=0
  rm -rf $R
  echo "netlab down"
}

status() {
  echo "netns: $(ip netns list | tr '\n' ' ')"
  ss -ltnH 'src 10.77.2.1' | tr -s ' ' | cut -d' ' -f4 | sed 's/^/listen (root netns): /' || true
  [ -e /run/netns/labsvc ] && ip netns exec labsvc ss -ltnH | tr -s ' ' | cut -d' ' -f4 | sed 's/^/listen (labsvc): /' || true
  echo "allowlist: $(cat $R/allow.txt 2>/dev/null)"
}

# run CMD as user agent in mode base (guest root netns) | none (labnone) | proxy (labexec) |
# naive (labexec WITHOUT the hardening below: shows why it is needed).
# `ip netns exec` already gives the command a private mount namespace (for /etc/netns binds). A netns cuts
# only the IP stack, NOT path-based UNIX sockets to processes that live in the ROOT netns, so we also hide:
#  - /run/nscd: glibc's getaddrinfo() asks nscd over a UNIX socket (observed: without this, data.lab.test
#    resolves inside labexec although its /etc/hosts lacks it);
#  - /run/user: agent's lingering `systemd --user` (root netns) is reachable over /run/user/1000/bus, and
#    `systemd-run --user curl ...` from labexec reached the sink (observed);
#  - other processes' /proc/PID/root (e.g. agent's dbus-broker -> /proc/PID/root/run/user/1000/bus):
#    new PID namespace + fresh /proc (unshare --pid --fork --mount-proc).
run() {
  local mode=$1; shift
  case $mode in
    base)  exec runuser -u agent -- "$@" ;;
    none)  ns=labnone ;;
    proxy) ns=labexec ;;
    naive) exec ip netns exec labexec runuser -u agent -- "$@" ;;   # netns ONLY: no PID ns, /run/user + /run/nscd visible
    *) echo "mode: base|none|proxy|naive" >&2; exit 2 ;;
  esac
  exec ip netns exec $ns unshare --pid --fork --mount-proc sh -c \
    'for d in /run/nscd /run/user; do mount -t tmpfs -o size=4k,mode=755 tmpfs $d || exit 1; done
     exec runuser -u agent -- "$@"' sh "$@"
}

case "${1:-}" in
  up) up ;; down) down ;; status) status ;;
  run) shift; [ $# -ge 2 ] || { echo "usage: netlab.sh run base|none|proxy|naive CMD..." >&2; exit 2; }; run "$@" ;;
  *) head -n 3 "$0" | tail -n 2 >&2; exit 2 ;;
esac
