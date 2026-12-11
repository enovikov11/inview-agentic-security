#!/usr/bin/env bash
# Check for slide 2-4-container-anatomy: runs its 3 scripts, asserts the promised output, plus deeper podman invariants.
. "$(dirname "$0")/lib.sh"
WS='[[:space:]]+'

step 1 420
expect "image loaded offline" 'Loaded image: localhost/labbox:latest' "$OUT"
expect "/etc/subuid range of agent" '^agent:100000:65536$' "$OUT"
expect "newuidmap is not setuid" '^-r-x--x--x$' "$OUT"
expect "newuidmap has file caps" 'newuidmap cap_setuid,cap_setpcap=ep$' "$OUT"
expect "uid_map: 0 -> 1000" "^${WS}0${WS}1000${WS}1\$" "$OUT"
expect "uid_map: 1 -> 100000 x65536" "^${WS}1${WS}100000${WS}65536\$" "$OUT"
expect "container uid 0" '^uid=0\(root\)' "$OUT"
expect "rootfs from the image (nix-support)" 'nix-support' "$OUT"
expect "guest HOME not visible" "/home/agent'?: No such file or directory" "$OUT"

step 2 420
expect "container process = guest process of agent" '^ *[0-9]+ agent +sleep$' "$OUT"
expect "own ns: user mnt pid net uts ipc cgroup, shared: time" \
  '^user=свой mnt=свой pid=свой net=свой uts=свой ipc=свой cgroup=свой time=общий$' "$OUT"
expect "cgroup v2 scope under user@1000 (delegated)" '^/user\.slice/user-1000\.slice/user@1000\.service/.*libpod-' "$OUT"
[ "$(grep -c '^67108864 32$' <<< "$OUT")" = 2 ] && ok "limits 64m/32 seen outside and inside" || bad "limits 64m/32 outside+inside"
expect "/ = overlay rw" '^overlay / overlay rw' "$OUT"
expect "/sys ro" '^sysfs /sys sysfs ro' "$OUT"
expect "/proc/sys ro" '^proc /proc/sys proc ro' "$OUT"
expect "200 MiB at --memory 64m -> OOM-kill" '^exit=137$' "$OUT"
expect_not "no leftover error from podman" 'Error: ' "$OUT"

step 3 420
expect "default CapEff = 11 caps" "^CapEff:${WS}00000000800405fb\$" "$OUT"
expect "decoded default caps" 'cap_chown,.*cap_sys_chroot,cap_setfcap$' "$OUT"
expect "default seccomp filter (mode 2)" "^Seccomp:${WS}2\$" "$OUT"
expect "--cap-drop=all -> CapEff 0" "^CapEff:${WS}0000000000000000\$" "$OUT"
expect "pasta: eth0 copied" "net\.interfaces${WS}lo, eth0\$" "$OUT"
expect "pasta: relay reachable" "^ALLOWED${WS}tcp:10\.0\.2\.100:8080" "$OUT"
expect "pasta: 10.0.2.2:22 refused" "^DENIED${WS}tcp:10\.0\.2\.2:22" "$OUT"
expect "--network=none: only lo" "net\.interfaces${WS}lo\$" "$OUT"
expect "--network=none: relay unreachable" 'unreachable \(ENETUNREACH\)' "$OUT"

# --- deeper invariants (from the old slide check)
o=$(g 'pid=$(podman run -d --rm labbox sleep 60); p=$(podman inspect -f "{{.State.Pid}}" $pid)
  echo "$(readlink /proc/$p/ns/user) $(podman unshare readlink /proc/self/ns/user)"; podman rm -f -t0 $pid >/dev/null')
expect "all containers of agent share podman's userns" '^(user:\[[0-9]+\]) \1$' "$o"
o=$(g 'cat /sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/cgroup.controllers')
expect "controllers delegated to user@1000" '^cpu io memory pids$' "$o"
o=$(g 'podman run --rm --pids-limit 32 labbox python3 -c "
import os, time
n = 0
try:
    while True:
        if os.fork() == 0: time.sleep(3); os._exit(0)
        n += 1
except OSError as e: print(\"forks:\", n, e.strerror)"')
expect "--pids-limit 32: fork fails" '^forks: [0-9]+ Resource temporarily unavailable$' "$o"
o=$(g 'podman run --rm --cpuset-cpus 0 labbox true 2>&1 | head -c 300')
expect "cpuset controller NOT delegated (rootless)" 'controller .cpuset. is not available' "$o"
o=$(g 'podman ps -a --format "{{.Names}}"')
expect_not "no containers left behind" '.' "$o"
finish
