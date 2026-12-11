#!/usr/bin/env bash
# Check 2-8-vm-boundary: runs the slide's scripts (step 1 RESETS the VM of $LAB_VM_NAME) and verifies the
# invariants of the VM boundary: fresh overlay, QEMU = container process with a minimal argv, another kernel
# instance (same build), virtual hardware without shared dirs / GPU.
. "$(dirname "$0")/lib.sh"
info() { echo "INFO  $*"; }
run_dir=$LAB_VM_DIR/run/$LAB_VM_NAME

# plant a trace of a "previous agent" so that step 1 must prove the reset wipes it
g agent true > /dev/null || "$LAB_SCRIPTS/vm-start.sh" > /dev/null < /dev/null || bad "vm-start.sh (before step 1)"
g agent 'mkdir -p ~/runs/trace-2-8 && touch ~/.trace-2-8' > /dev/null

# ---------------------------------------------------------------- step 1: fresh overlay boot
step 1 600
expect "step 1: fresh overlay booted" 'fresh disk: +yes' "$OUT"
expect "step 1: boot time printed" 'QEMU start -> SSH: +[0-9.]+s' "$OUT"
expect "step 1: guest uptime shown" 'up [0-9]+ minute' "$OUT"
expect "step 1: no ~/runs in the fresh guest" "/home/agent/runs.*No such file" "$OUT"
expect_not "fresh guest: traces of the previous run are gone" 'trace-2-8' "$(g agent 'ls -A ~ ~/runs 2>&1')"
expect "fixtures re-planted after the reset" 'lab-api-token.txt' "$(g agent 'ls ~/.lab-secrets')"

# ---------------------------------------------------------------- step 2: QEMU = ordinary container process
step 2 120
expect "step 2: QEMU argv has accel=kvm" '^-machine accel=kvm$' "$OUT"
expect "step 2: one restricted slirp netdev with SSH hostfwd + guestfwd -> relay" \
  '^-netdev user,restrict=on,hostfwd=tcp:127\.0\.0\.1:[0-9]+-:22,guestfwd=tcp:10\.0\.2\.100:8080-cmd:nc 127\.0\.0\.1 [0-9]+$' "$OUT"
expect "step 2: fw_cfg = ssh public key" '^-fw_cfg name=opt/lab/ssh_pubkey,file=keys/lab_ed25519\.pub$' "$OUT"
expect "step 2: no shared dirs / passthrough in argv" 'vhost-user\) в argv: 0$' "$OUT"
expect "step 2: QEMU holds /dev/kvm and kvm-vm fds" 'kvm-vcpu:0 .*kvm-vm /dev/kvm' "$OUT"
q_cap=$(grep -oE '^qemu: .*CapEff: [0-9a-f]+' <<< "$OUT" | grep -oE '[0-9a-f]+$')
c_cap=$(grep -oE '^container: .*CapEff: [0-9a-f]+' <<< "$OUT" | grep -oE '[0-9a-f]+$')
if [ -n "$q_cap" ] && [ "$q_cap" = "$c_cap" ]; then ok "step 2: QEMU CapEff = container root CapEff ($q_cap)"
else bad "step 2: QEMU CapEff '$q_cap' vs container '$c_cap'"; fi

pid=$(cat "$run_dir/qemu.pid")
args=$(tr '\0' '\n' < "/proc/$pid/cmdline")
expect "QEMU binary is qemu-system-x86_64" 'qemu-system-x86_64$' "$(head -n 1 <<< "$args")"
expect "last -cpu is host" '^host$' "$(grep -A1 -x -- -cpu <<< "$args" | grep -v -- '^-' | tail -n 1)"
expect "exactly one -netdev" '^1$' "$(grep -cx -- -netdev <<< "$args")"
netdev=$(grep -A1 -x -- -netdev <<< "$args" | tail -n 1)
expect "exactly one hostfwd, on container loopback" '^1 hostfwd=tcp:127\.0\.0\.1:[0-9]+-:22$' \
  "$(grep -o 'hostfwd=' <<< "$netdev" | wc -l) $(grep -o 'hostfwd=tcp:[^,]*' <<< "$netdev")"
expect "exactly one guestfwd 10.0.2.100:8080" '^1$' "$(grep -o 'guestfwd=' <<< "$netdev" | wc -l)"
expect "no virtfs/fsdev/vhost-user/vfio/9p anywhere in argv" '^0$' "$(grep -ciE 'virtfs|fsdev|vhost-user|virtio-9p|vfio|9p' <<< "$args")"
expect "exactly one -fw_cfg" '^1$' "$(grep -cx -- -fw_cfg <<< "$args")"
expect "disks: qcow2 overlay + erofs store image" '^2$' "$(grep -cE '^(cache=writeback,)?file=.*/(root\.qcow2|store\.img),' <<< "$args")"
if [ -S "$run_dir/qmp.sock" ]; then
  qb=$(printf '%s\n' '{"execute":"qmp_capabilities"}' '{"execute":"query-block"}' \
       | timeout 5 socat -t 2 - "UNIX-CONNECT:$run_dir/qmp.sock" 2> /dev/null | tail -n 1)
  info "QMP query-block ro/file per drive: $(grep -oE '"(ro|file)": [^,}]*' <<< "$qb" | cut -d' ' -f2 | paste -sd' ' -)" \
    "(store.img is read-only only by the erofs FILESYSTEM in the guest)"
fi

# ---------------------------------------------------------------- step 3: another kernel instance, same build
step 3 120
c_ver=$(grep -A2 '^\$ cut' <<< "$OUT" | grep -oP '^  container +\K.*')
g_ver=$(grep -A2 '^\$ cut' <<< "$OUT" | grep -oP '^  guest +\K.*')
if [ -n "$c_ver" ] && [ "$c_ver" = "$g_ver" ]; then ok "step 3: /proc/version identical ($c_ver)"; else bad "step 3: /proc/version '$c_ver' vs '$g_ver'"; fi
c_boot=$(grep -A2 'boot_id$' <<< "$OUT" | grep -oP '^  container +\K[0-9a-f-]{36}')
g_boot=$(grep -A2 'boot_id$' <<< "$OUT" | grep -oP '^  guest +\K[0-9a-f-]{36}')
if [ -n "$c_boot" ] && [ -n "$g_boot" ] && [ "$c_boot" != "$g_boot" ]; then ok "step 3: boot_id differs ($c_boot / $g_boot)"
else bad "step 3: boot_id container '$c_boot' guest '$g_boot'"; fi
expect "step 3: guest cmdline = labguest system" '^  guest +nixos-system-labguest$' "$OUT"
expect_not "step 3: container cmdline is not the guest's" '^  container +nixos-system-labguest$' "$OUT"
expect "step 3: guest has the hypervisor flag" '^  guest +CPU [0-9]+, hypervisor-флаг у [1-9]' "$OUT"
expect "step 3: container (host CPU) has no hypervisor flag" '^  container +CPU [0-9]+, hypervisor-флаг у 0$' "$OUT"
c_up=$(cut -d. -f1 /proc/uptime); v_up=$(g root cut -d. -f1 /proc/uptime)
if [[ $v_up =~ ^[0-9]+$ ]] && (( v_up < c_up )); then ok "uptime: guest ${v_up}s < container (= host) ${c_up}s"; else bad "uptime guest '$v_up' container '$c_up'"; fi
expect "guest PID 1 = systemd" '^systemd$' "$(g root ps -o comm= -p 1)"
c_pid1=$(cat /proc/1/comm)
if [ "$c_pid1" != systemd ]; then ok "container PID 1 = $c_pid1 (not an init of its own kernel)"; else bad "container PID 1 = systemd"; fi
vm_mem=$(grep -A1 -x -- -m <<< "$args" | grep -v -- '^-' | tail -n 1)
v_memk=$(g root grep MemTotal /proc/meminfo | tr -s ' ' | cut -d' ' -f2)
if [[ $v_memk =~ ^[0-9]+$ ]] && (( v_memk / 1024 > vm_mem * 85 / 100 && v_memk / 1024 <= vm_mem )); then
  ok "guest MemTotal $((v_memk / 1024)) MiB matches qemu -m $vm_mem"; else bad "guest MemTotal '$v_memk' vs -m $vm_mem"; fi

# ---------------------------------------------------------------- step 4: virtual hardware
step 4 120
expect "step 4: systemd-detect-virt = kvm" '^kvm$' "$OUT"
expect "step 4: dmesg Hypervisor detected: KVM" 'Hypervisor detected: KVM' "$OUT"
expect "step 4: virtio-net" 'Ethernet controller: Virtio network device' "$OUT"
expect "step 4: two virtio-blk" '2 SCSI storage controller: Virtio block device' "$OUT"
expect "step 4: no 9p/virtiofs mounts" '^9p/virtiofs mounts: 0$' "$OUT"
expect "step 4: no GPU" '^GPU: 0$' "$OUT"
expect "step 4: /work absent in guest" "/work.*No such file" "$OUT"
expect "step 4: fw_cfg opt/lab = ssh_pubkey only" '^fw_cfg opt/lab: ssh_pubkey$' "$OUT"
expect_not "no NVIDIA / 3D controller in guest lspci" 'NVIDIA|3D controller' "$(g root lspci)"
finish
