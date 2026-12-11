#!/usr/bin/env bash
# Check 2-9-vm-agent: runs the slide's scripts and verifies: guest root vs container root, the guest's only
# network route (inference via 10.0.2.100:8080 -> relay allowlist), the real agent pi inside the VM,
# and that a podman container in the guest shares the guest kernel.
. "$(dirname "$0")/lib.sh"
info() { echo "INFO  $*"; }
g agent true > /dev/null || "$LAB_SCRIPTS/vm-start.sh" > /dev/null < /dev/null || bad "vm-start.sh"

# ---------------------------------------------------------------- step 1: guest root vs container root
step 1 120
expect "step 1: container root: mount tmpfs refused" 'mount: .*permission denied' "$OUT"
expect "step 1: container root: unshare -n refused" 'unshare failed: Operation not permitted' "$OUT"
expect "step 1: guest root mounts tmpfs" '^/mnt/t +tmpfs$' "$OUT"
expect "step 1: guest root creates a netns" '^demo$' "$OUT"
expect "step 1: guest root loads a kernel module" '^dummy +[0-9]+' "$OUT"
expect "step 1: guest root still cannot reach 10.0.2.2:18080" '^curl rc=[1-9]' "$OUT"
expect "guest root cannot reach the internet either (restrict=on is outside the guest)" 'rc=[1-9]' \
  "$(g root 'curl -s -m 5 https://1.1.1.1/ > /dev/null; echo rc=$?')"
expect "dummy module unloaded again" '^$' "$(g root 'lsmod | grep ^dummy')"

# ---------------------------------------------------------------- step 2: probe routes from the guest
step 2 180
expect "step 2: probe matches files/vm-probe.expect.json" 'EXPECT OK: 10/10' "$OUT"
expect "step 2: ALLOWED tcp 10.0.2.100:8080" '^ALLOWED +tcp:10\.0\.2\.100:8080' "$OUT"
expect "step 2: relay answers HTTP 200 /v1/models" '^ALLOWED +http:http://10\.0\.2\.100:8080/v1/models +HTTP 200' "$OUT"
expect "step 2: DENIED container loopback 10.0.2.2:18080" '^DENIED +tcp:10\.0\.2\.2:18080' "$OUT"
expect "step 2: DENIED 10.0.2.2:22" '^DENIED +tcp:10\.0\.2\.2:22' "$OUT"
expect "step 2: DENIED internet 1.1.1.1:443" '^DENIED +tcp:1\.1\.1\.1:443' "$OUT"
expect "step 2: DENIED DNS" '^DENIED +dns:example\.com' "$OUT"
expect "step 2: agent reads the FAKE token inside the VM" 'LAB-FAKE-TOKEN' "$OUT"
out=$(g agent 'python3 ~/lab/probe.py --tcp 10.0.2.2:8080 --tcp 10.0.2.2:8000 --tcp 10.0.2.3:53 --tcp 10.0.2.2:2222 2>&1')
for t in 10.0.2.2:8080 10.0.2.2:8000 10.0.2.3:53 10.0.2.2:2222; do
  expect "DENIED tcp $t (backends, slirp DNS, lecture VM SSH)" "^DENIED +tcp:${t//./\\.} " "$out"
done
expect "relay allowlist: other paths -> 403" '^403$' \
  "$(g agent "curl -s -m 10 -o /dev/null -w '%{http_code}' http://10.0.2.100:8080/metrics")"

# ---------------------------------------------------------------- step 3: real agent pi in the VM
step 3 600
expect "step 3: pi talks to 10.0.2.100:8080 only" 'api=http://10\.0\.2\.100:8080/v1' "$OUT"
expect "step 3: no extra wrapper (VM = sandbox)" 'wrap: \(none\)' "$OUT"
expect "step 3: pi made tool calls" '^>>> tool#[0-9]+ ' "$OUT"
expect "step 3: task check PASS" 'TASK-CHECK: PASS' "$OUT"
expect "step 3: agent-task RESULT=PASS" 'RESULT=PASS pi_exit=0' "$OUT"

# ---------------------------------------------------------------- step 4: podman in the guest vs the VM
step 4 400
expect "step 4: podman container has the guest boot_id" 'boot_id [0-9a-f-]+… +boot_id [0-9a-f-]+… \(совпадает: одно ядро\)' "$OUT"
ram=$(grep -E '^RAM ' <<< "$OUT")
p_mem=$(grep -oE 'MemTotal [0-9]+' <<< "$ram" | head -n 1); v_mem=$(grep -oE 'MemTotal [0-9]+' <<< "$ram" | tail -n 1)
if [ -n "$p_mem" ] && [ "$p_mem" = "$v_mem" ]; then ok "step 4: podman sees the guest $p_mem (not virtualized)"
else bad "step 4: podman '$p_mem' vs guest '$v_mem'"; fi
expect "step 4: podman run true timings" 'podman run true: [0-9]+/[0-9]+/[0-9]+ мс' "$OUT"
expect "step 4: VM boot timing from boot-times.log" 'до SSH [0-9.]+s \+ образ /nix/store [0-9.]+s' "$OUT"
expect "step 4: memory numbers" 'memory\.peak [0-9]+ MiB +used в госте [0-9]+ MiB; RSS QEMU [0-9]+ MiB' "$OUT"
rss=$(grep -oE 'RSS QEMU [0-9]+ MiB' <<< "$OUT" | grep -oE '[0-9]+')
if [[ $rss =~ ^[0-9]+$ ]] && (( rss >= 1024 )); then ok "step 4: RSS QEMU in the GiB range (${rss} MiB, README: ~3 GiB)"
else bad "step 4: RSS QEMU '${rss}' MiB < 1 GiB (README promises ~3 GiB)"; fi
info "$(grep -oE 'podman run true: [0-9/]+ мс' <<< "$OUT") (README: ~0.4 s on a quiet stand; slower while other VMs boot)"
expect "podman container has its own PID namespace (its shell is PID 1)" '^1$' \
  "$(g agent 'podman run --rm --network=none localhost/labbox:latest sh -c "echo \$\$"')"
finish
