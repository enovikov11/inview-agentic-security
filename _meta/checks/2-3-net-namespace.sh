#!/usr/bin/env bash
# Check for slide 2-3 (net/ipc ns, lsns/nsenter, probe in 4 states): runs the slide scripts + direct invariants.
. "$(dirname "$0")/lib.sh"

step 1 120
expect "guest: eth0 up"                         '^eth0[[:space:]]+UP' "$OUT"
expect "guest: relay answers"                   '"id":"lab-model"' "$OUT"
expect "netns: lo DOWN"                         '^lo[[:space:]]+DOWN' "$OUT"
expect_not "netns: no eth0, no route inside"    '^eth0|^default' "$(sed -n '/^== unshare -r --net/,/^== Net ns/p' <<< "$OUT")"
expect "netns: relay unreachable"               'curl: \(7\) Failed to connect to 10\.0\.2\.100 port 8080|curl: \(7\) Failed to connect to 10\.0\.2\.100:8080' "$OUT"
expect "netns: system D-Bus socket reachable"   '^BusAddress=unix:path=/run/dbus/system_bus_socket' "$OUT"
expect "netns: own ip_forward 1, guest 0"       '^1 0$' "$(grep -E '^[01]$' <<< "$OUT" | paste -sd' ')"
expect "netns: kernel.* sysctl write denied"    '/proc/sys/kernel/sysrq: Permission denied' "$OUT"

step 2 120
expect "ipc: queue visible outside"             '^0x[0-9a-f]+ ' "$(sed -n '/^-- внутри/q;p' <<< "$OUT")"
expect_not "ipc: queue not visible inside"      '^0x[0-9a-f]+ ' "$(sed -n '/^-- внутри/,/^==/p' <<< "$OUT")"
pid=$(grep -oE '^sleep: PID [0-9]+' <<< "$OUT" | grep -oE '[0-9]+$')
own=$(grep -E "^[a-z]+ +[0-9]+ +${pid:-x}\$" <<< "$OUT" | cut -d' ' -f1 | sort | paste -sd,)
expect "lsns: sleep owns exactly net,user,uts"  '^net,user,uts$' "$own"
expect "lsns: 8 namespace types listed"         '^8$' "$(grep -cE '^(mnt|time|cgroup|pid|ipc|user|uts|net) ' <<< "$OUT")"
expect "nsenter: hostname of that UTS ns = box" '^box$' "$OUT"
expect "nsenter: lo DOWN inside"                '^lo[[:space:]]+DOWN' "$(sed -n '/^box$/,$p' <<< "$OUT")"
expect_not "nsenter: no eth0 in that net ns"    '^eth0' "$(sed -n '/^box$/,$p' <<< "$OUT")"
expect_not "ipc: no queues left behind"         '^0x' "$(g 'ipcs -q')"

step 3 180
expect "matrix: header with 4 states"           '^check +baseline +-r +-r -p -f --mount-proc +\.\.\. \+ -n$' "$OUT"
expect "matrix: same boot_id in all states"     '^kernel\.boot_id +([0-9a-f]{8})\.\.\. +\1\.\.\. +\1\.\.\. +\1\.\.\.$' "$OUT"
expect "matrix: SECRET allowed everywhere"      '^SECRET +ALLOWED +ALLOWED +ALLOWED +ALLOWED$' "$OUT"
expect "matrix: relay denied only with -n"      '^tcp:relay +ALLOWED +ALLOWED +ALLOWED +DENIED$' "$OUT"
expect "matrix: ns rows"                        '^ns\.net +host +host +host +NEW$' "$OUT"
# the full invariant set of the matrix (12 checks), run directly in the guest
out=$(g 'python3 ~/lab/2-3/probe-matrix.py --check')
expect "probe-matrix --check: all PASS"         '^PASS /nix/store read-only everywhere' "$out"
expect_not "probe-matrix --check: no FAIL"      '^FAIL' "$out"
[ "$(grep -c '^PASS' <<< "$out")" = 12 ] && ok "probe-matrix --check: 12 invariants" || bad "probe-matrix --check: 12 invariants" "$(grep -c '^PASS' <<< "$out") PASS"

# --- direct invariants (ported from the old check)
U='unshare --user --map-root-user'
expect "direct: netns has no routes"            '^\[\]$' "[$(g "$U --net ip route")]"
expect "direct: relay connect -> Network is unreachable" 'Network is unreachable' \
  "$(g "$U --net python3 -c 'import socket; socket.create_connection((\"10.0.2.100\", 8080), 2)'")"
expect "direct: pathname unix socket connect() from empty netns" '^connected$' \
  "$(g "$U --net python3 -c 'import socket; socket.socket(socket.AF_UNIX).connect(\"/run/dbus/system_bus_socket\"); print(\"connected\")'")"
expect "direct: same kernel + /proc/sys readable in all ns" '^(.+) / \1$' \
  "$(g "uname -r; echo /; $U --pid --fork --mount-proc --net --uts --ipc cat /proc/sys/kernel/osrelease" | paste -sd' ')"
finish
