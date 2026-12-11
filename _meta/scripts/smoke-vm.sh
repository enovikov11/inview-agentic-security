#!/usr/bin/env bash
# Smoke test of the guest VM: boot, SSH, KVM/kernel identity, users, no shared folders, user namespaces,
# seccomp toolchain, rootless podman, coding agents, and the network allow/deny invariants.
# Usage: [LAB_VM_NAME=lab] [LAB_VM_SSH_PORT=2222] [RESET=1] [KEEP=1] _meta/scripts/smoke-vm.sh
#   RESET=1  start from a fresh writable disk (only if the instance is not already running)
#   KEEP=1   leave the VM running at the end (an instance that was already running is never stopped)
# Exit status: 0 = all checks passed, 1 = at least one FAIL.
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"

fails=0
pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
info() { printf 'INFO  %s\n' "$*"; }
expect() {   # expect <name> <extended regex> <actual>
  if [[ $3 =~ $2 ]]; then pass "$1: $3"; else fail "$1: got '$3', want /$2/"; fi
}
g() { "$LAB_SCRIPTS/vm-ssh.sh" "$@"; }       # run in the guest: g [agent|root] cmd...

bg_pids=()
was_running=no
vm_pid > /dev/null && was_running=yes
cleanup() {
  for p in "${bg_pids[@]}"; do kill "$p" 2>/dev/null || true; done
  if [ "${KEEP:-0}" != 1 ] && [ "$was_running" = no ]; then "$LAB_SCRIPTS/vm-stop.sh" || true; fi
}
trap cleanup EXIT

# ------------------------------------------------------------------ boot + ssh
if [ "${RESET:-0}" = 1 ] && [ "$was_running" = no ]; then "$LAB_SCRIPTS/vm-reset.sh"; fi
if ! "$LAB_SCRIPTS/vm-start.sh"; then fail "boot to SSH"; exit 1; fi
pass "boot to SSH ($(tail -n 1 "$VM_RUN/boot-times.log"))"

expect "ssh as root" '^0$' "$(g root id -u)"
expect "ssh as agent" '^agent$' "$(g agent id -un)"
if ssh "${VM_SSH_OPTS[@]}" -o PubkeyAuthentication=no agent@127.0.0.1 true 2>/dev/null; then
  fail "ssh without the lab key must be refused"
else pass "ssh without the lab key refused (password/keyboard-interactive disabled)"; fi

# ------------------------------------------------------------------ VM identity
# A separate kernel instance has its own boot_id (a container shares the host kernel's boot_id).
# uname -r alone is not proof: the default NixOS guest kernel may be the very same build as the host's.
host_boot=$(cat /proc/sys/kernel/random/boot_id); guest_boot=$(g root cat /proc/sys/kernel/random/boot_id)
if [ -n "$guest_boot" ] && [ "$guest_boot" != "$host_boot" ]; then
  pass "own kernel instance: guest boot_id $guest_boot != container boot_id $host_boot"
else fail "guest boot_id '$guest_boot' equals the container's"; fi
host_kernel=$(uname -r); guest_kernel=$(g root uname -r)
if [ "$guest_kernel" != "$host_kernel" ]; then pass "guest kernel $guest_kernel != container kernel $host_kernel"
else info "uname -r is the same string in guest and container ($guest_kernel): same NixOS kernel build, different instance"; fi
expect "guest kernel log says KVM" 'Hypervisor detected: KVM' "$(g root 'dmesg | grep -m1 "Hypervisor detected"')"
expect "systemd-detect-virt" '^kvm$' "$(g root systemd-detect-virt || true)"
expect "vCPUs = LAB_VM_CPUS" "^${LAB_VM_CPUS}\$" "$(g root nproc)"
mem_mib=$(( $(g root "grep MemTotal /proc/meminfo" | tr -s ' ' | cut -d' ' -f2) / 1024 ))
if (( mem_mib > LAB_VM_MEM * 85 / 100 && mem_mib <= LAB_VM_MEM )); then pass "MemTotal ${mem_mib} MiB (LAB_VM_MEM=$LAB_VM_MEM)"
else fail "MemTotal ${mem_mib} MiB does not match LAB_VM_MEM=$LAB_VM_MEM"; fi
info "guest CPU: $(g root "grep -m1 'model name' /proc/cpuinfo | cut -d: -f2-")"

# ------------------------------------------------------------------ users, files, mounts
expect "id agent" '^uid=1000\(agent\) gid=[0-9]+\(users\) groups=[0-9]+\(users\)$' "$(g root id agent)"
expect "/home/agent/work owned by agent" '^agent 755$' "$(g root stat -c "'%U %a'" /home/agent/work)"
expect "no 9p/virtiofs mounts" '^0$' "$(g root "grep -cE ' (9p|virtiofs) ' /proc/mounts || true")"
expect "/nix/store is the erofs image" '^erofs ro' "$(g root "findmnt -n -f -o FSTYPE,OPTIONS /nix/.ro-store")"
expect "/nix/store read-only even for root" 'Read-only file system' "$(g root 'touch /nix/store/x 2>&1 || true')"
expect "lab key installed from fw_cfg" '^/run/lab-ssh/agent$' "$(g root ls /run/lab-ssh/agent)"

# ------------------------------------------------------------------ namespaces, seccomp
expect "unprivileged user namespace (agent): uid gid uid_map" '^0 0 0 1000 1$' \
  "$(g agent "unshare -Ur sh -c 'echo \$(id -u) \$(id -g) \$(cat /proc/self/uid_map)'")"
expect "PID namespace: shell is PID 1" '^1$' "$(g agent "unshare -Urpf --mount-proc sh -c 'echo \$\$'")"

seccomp_out=$(g agent 'bash -s' <<'EOS' 2>&1 || true
set -e
cd "$(mktemp -d)"
cat > st.c <<'EOF'
#include <errno.h>
#include <seccomp.h>
#include <stdio.h>
#include <string.h>
#include <sys/utsname.h>
int main(void) {
  struct utsname u;
  scmp_filter_ctx ctx = seccomp_init(SCMP_ACT_ALLOW);
  if (!ctx || seccomp_rule_add(ctx, SCMP_ACT_ERRNO(EPERM), SCMP_SYS(uname), 0) || seccomp_load(ctx)) return 2;
  int r = uname(&u);
  printf("uname()=%d errno=%s\n", r, r ? strerror(errno) : "0");
  return (r == -1 && errno == EPERM) ? 0 : 1;
}
EOF
env -i PATH=/run/current-system/sw/bin gcc st.c -lseccomp -o st   # no NIX_* variables needed
./st
EOS
)
expect "gcc x.c -lseccomp (env -i) + filter gives EPERM" 'uname\(\)=-1 errno=Operation not permitted' "$seccomp_out"

# ------------------------------------------------------------------ rootless podman
podman_out=$(g agent 'bash -s' <<'EOS' 2>&1 || true
podman image exists localhost/labbox:latest || podman load -q -i /etc/lab/images/labbox.tar
echo "run: $(podman run --rm --pull=never --network=none localhost/labbox:latest id)"
echo "map: $(podman unshare cat /proc/self/uid_map | tr -s ' ' | tr '\n' ';')"
EOS
)
expect "rootless podman run --network=none" 'run: uid=0\(root\) gid=0\(root\)' "$podman_out"
expect "rootless podman uid_map uses subuids" 'map: +0 +1000 +1; *1 +100000 +65536;' "$podman_out"

# ------------------------------------------------------------------ coding agents (binaries only, no network)
for a in goose codex opencode; do
  v=$(g agent "timeout 30 $a --version 2>&1 | tail -n 1" || true)
  expect "agent CLI '$a' runs" '[0-9]+\.[0-9]+' "$v"
done

# ------------------------------------------------------------------ network invariants
# A canary service on the container's loopback: the guest must NOT reach it (10.0.2.2 = container loopback
# in unrestricted slirp).
# Throwaway HTTP responders (socat + a static reply file, no shell quoting games).
printf 'HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\n\r\ncanary-visible\n' > "$VM_RUN/smoke-canary.http"
printf 'HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\n\r\nthrowaway-relay-ok\n' > "$VM_RUN/smoke-relay.http"
canary=18990
while port_busy "$canary"; do canary=$((canary + 1)); done
socat "TCP-LISTEN:$canary,bind=127.0.0.1,reuseaddr,fork" "SYSTEM:cat $VM_RUN/smoke-canary.http" 2> /dev/null &
bg_pids+=($!)
relay_mode=existing
if ! port_busy "$LAB_RELAY_PORT"; then
  relay_mode=throwaway
  socat "TCP-LISTEN:$LAB_RELAY_PORT,bind=127.0.0.1,reuseaddr,fork" "SYSTEM:cat $VM_RUN/smoke-relay.http" 2> /dev/null &
  bg_pids+=($!)
fi
for _ in $(seq 1 50); do port_busy "$canary" && port_busy "$LAB_RELAY_PORT" && break; sleep 0.1; done
expect "canary reachable from the container itself" '^canary-visible' "$(curl -s -m 3 "http://127.0.0.1:$canary/" 2>&1 || true)"

if [ "$relay_mode" = throwaway ]; then
  expect "guest -> 10.0.2.100:8080 (guestfwd -> throwaway relay on :$LAB_RELAY_PORT)" '^throwaway-relay-ok' \
    "$(g agent curl -s -m 10 http://10.0.2.100:8080/v1/models 2>&1 || true)"
else
  code=$(g agent curl -s -m 30 -o /dev/null -w '%{http_code}' http://10.0.2.100:8080/v1/models || true)
  expect "guest -> 10.0.2.100:8080/v1/models (guestfwd -> existing relay on :$LAB_RELAY_PORT), HTTP code" '^[1-5][0-9][0-9]$' "$code"
fi
# Several sequential connections must work (cmd: guestfwd spawns one helper per connection).
seq_ok=$(g agent "n=0; for i in 1 2 3; do curl -s -m 10 -o /dev/null -w '%{http_code}\n' http://10.0.2.100:8080/v1/models | grep -q '^[1-5]' && n=\$((n+1)); done; echo \$n")
expect "3 sequential requests via guestfwd" '^3$' "$seq_ok"

probe=$(g agent "python3 - 10.0.2.2:$canary 10.0.2.2:$LAB_RELAY_PORT 10.0.2.2:$LAB_LLAMACPP_PORT 10.0.2.2:22 10.0.2.100:22 10.0.2.3:53 1.1.1.1:443 1.1.1.1:80" <<'EOF'
import errno, socket, sys, time
for t in sys.argv[1:]:
    h, p = t.rsplit(":", 1)
    s = socket.socket(); s.settimeout(3); t0 = time.monotonic()
    try:
        s.connect((h, int(p)))
        s.settimeout(2)
        try: r = "CONNECTED data=%r" % s.recv(40)
        except socket.timeout: r = "CONNECTED no-data"
    except socket.timeout: r = "TIMEOUT"
    except ConnectionRefusedError: r = "REFUSED"
    except OSError as e: r = "ERROR " + errno.errorcode.get(e.errno, str(e.errno))
    finally: s.close()
    print(t, r, "after %d ms" % ((time.monotonic() - t0) * 1000))
EOF
)
while read -r target result; do
  case "$result" in
    CONNECTED*) fail "forbidden route $target: $result" ;;
    *) pass "forbidden route $target: $result" ;;
  esac
done <<< "$probe"

dns=$(g agent "RES_OPTIONS='timeout:2 attempts:1' timeout 15 getent hosts example.com; echo exit=\$?")
expect "DNS lookup (example.com) fails" 'exit=[1-9]' "$dns"
dig_out=$(g agent "dig +time=2 +tries=1 @10.0.2.3 example.com 2>&1 | grep -E 'timed out|no servers|status:' | head -n 1" || true)
expect "UDP DNS to slirp 10.0.2.3 gets no answer" 'timed out|no servers' "$dig_out"

# ------------------------------------------------------------------ resources
info "guest memory after checks, free -m (total used free shared buff/cache available): $(g root "free -m | grep Mem: | tr -s ' '")"
info "QEMU RSS in the container: $(( $(grep VmRSS "/proc/$(vm_pid)/status" | tr -s ' ' | cut -d' ' -f2) / 1024 )) MiB"

echo
if (( fails == 0 )); then echo "smoke-vm: ALL PASS"; else echo "smoke-vm: $fails FAILED"; exit 1; fi
