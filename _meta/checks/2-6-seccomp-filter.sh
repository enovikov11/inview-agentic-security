#!/usr/bin/env bash
# 2-6-seccomp-filter: syscall ABI, seccomp-BPF denylist socket(AF_INET|AF_INET6) -> EPERM (inherited, masked arg0),
# no_new_privs (needed to load a filter unprivileged; setuid ignored under NNP).
. "$(dirname "$0")/lib.sh"

step 1 120
expect "strace curl: socket(AF_INET, SOCK_STREAM...)" 'socket\(AF_INET, SOCK_STREAM' "$OUT"
expect "strace curl: connect to 10.0.2.100:8080" 'connect\(.*htons\(8080\).*inet_addr\("10\.0\.2\.100"\)' "$OUT"
expect "curl first talks AF_UNIX to nscd" 'sa_family=AF_UNIX, sun_path="/var/run/nscd/socket"' "$OUT"
expect "strace -X raw: socket(0x2, 0x1...)" '^socket\(0x2, 0x1' "$OUT"
expect "scmp_sys_resolver socket = 41" '^41$' "$OUT"

step 2 180
expect "PFC: masked arg0 compare == AF_INET" 'a0\.lo32 & 0xffffffff == 2\)' "$OUT"
expect "PFC: masked arg0 compare == AF_INET6" 'a0\.lo32 & 0xffffffff == 10\)' "$OUT"
expect "PFC: default ALLOW (teaching denylist)" 'action ALLOW;' "$OUT"
expect "no filter: socket(0x100000002) creates an AF_INET socket" 'socket\(AF_INET\|1<<32\) = [0-9]+  OK  \(domain = AF_INET\)' "$OUT"
n=$(grep -cE '^(parent|child) +socket\(AF_INET(6|\|1<<32)? *\) = -1 EPERM' <<< "$OUT")
[ "$n" = 6 ] && ok "filter: AF_INET, AF_INET|1<<32, AF_INET6 -> EPERM in parent and child" || bad "EPERM rows" "got $n of 6"
n=$(grep -cE '^(parent|child) +socket\(AF_(UNIX|NETLINK) *\) = [0-9]+  OK' <<< "$OUT")
[ "$n" = 4 ] && ok "filter: AF_UNIX, AF_NETLINK still OK in parent and child" || bad "OK rows" "got $n of 4"
expect "child inherits the filter (Seccomp: 2)" '^child +pid [0-9]+ +Seccomp:	2' "$OUT"
expect "curl under the filter fails (exit 7)" 'rc=7' "$OUT"

step 3 120
expect "no NNP, no CAP_SYS_ADMIN: seccomp_load -> EACCES" 'seccomp_load: Permission denied' "$OUT"
expect "the ssh shell itself has NoNewPrivs: 0" 'NoNewPrivs:	0' "$OUT"
expect "setuid sudo without NNP runs as root (asks for a password)" 'password is required' "$OUT"
expect "under NNP setuid is ignored: sudo refuses" 'no new privileges" flag is set' "$OUT"

# --- deeper invariants (ported from the old slide check) ---
out=$(g 'cd ~/seccomp && ./sockdemo')
n=$(grep -c '  OK' <<< "$out")
[ "$n" = 10 ] && ok "no filter: all 5 socket kinds OK in parent and child" || bad "sockdemo unfiltered" "got $n OK of 10"
out=$(g 'cd ~/seccomp && ./seccomp-run -q --deny-inet -- ./sockdemo')
expect "child under seccomp-run has NoNewPrivs: 1, one filter" '^child +pid [0-9]+ +NoNewPrivs:	1' "$out"
expect "child Seccomp_filters: 1" '^child +pid [0-9]+ +Seccomp_filters:	1' "$out"
out=$(g '~/seccomp/seccomp-run --no-nnp-demo --deny-inet -- echo SHOULD-NOT-RUN; echo "rc=$?"')
expect_not "without NNP the program is not started unfiltered" 'SHOULD-NOT-RUN' "$out"
expect "without NNP seccomp-run exits 1" 'rc=1' "$out"
out=$(g '~/seccomp/seccomp-run -q --deny-inet -- python3 -c "import socket; socket.socket(socket.AF_INET6)" 2>&1')
expect "python AF_INET6 socket under the filter -> PermissionError" 'PermissionError: \[Errno 1\]' "$out"
out=$(g '~/seccomp/seccomp-run -q --deny-inet -- ~/seccomp/seccomp-run -q --deny-syscall mkdir -- sh -c "grep Seccomp_filters /proc/self/status; mkdir /tmp/s26-x 2>&1; rmdir /tmp/s26-x 2>/dev/null"')
expect "filters stack: a second seccomp-run adds a filter (Seccomp_filters: 2)" 'Seccomp_filters:	2' "$out"
expect "stacked filter denies mkdir" 'mkdir.*Operation not permitted' "$out"
finish
