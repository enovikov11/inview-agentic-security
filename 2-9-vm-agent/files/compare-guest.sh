#!/usr/bin/env bash
# GUEST side, user agent: the same guest kernel seen from the VM and from a rootless podman container inside it,
# plus start time and memory of the container. Output: "KEY value" lines (formatted by ../4-container-vs-vm.sh).
#   vm-ssh.sh agent 'bash -s' < compare-guest.sh            (workspace: ~/work/textstats)
set -euo pipefail
IMG=localhost/labbox:latest
ws=${1:-$HOME/work/textstats}
[ -f "$ws/Makefile" ] || { echo "no workspace with a Makefile: $ws" >&2; exit 2; }
ms() { echo $(( $(date +%s%N) / 1000000 )); }
pr() { timeout 120 podman run --rm --network=none "$@"; }
memtotal='grep MemTotal /proc/meminfo | tr -s " " | cut -d" " -f2'      # labbox has no awk

podman image exists "$IMG" || timeout 180 podman load -q -i /etc/lab/images/labbox.tar > /dev/null
pr "$IMG" true    # warm-up (storage, conmon, crun caches)

echo "GUEST_BOOT_ID $(cat /proc/sys/kernel/random/boot_id)"
echo "PODMAN_BOOT_ID $(pr "$IMG" cat /proc/sys/kernel/random/boot_id)"
echo "GUEST_MEMTOTAL_KB $(sh -c "$memtotal")"
echo "PODMAN_MEMTOTAL_KB $(pr "$IMG" sh -c "$memtotal")"
for i in 1 2 3; do
  t0=$(ms); pr "$IMG" true; echo "PODMAN_RUN_TRUE_MS $(( $(ms) - t0 ))"
done
# memory of a real job in the container: its own cgroup v2 leaf, read inside the container
echo "PODMAN_BUILD_PEAK_KB $(pr -v "$ws:/w" -w /w "$IMG" sh -c \
  'make -s clean > /dev/null; make -s build/textstats build/test_stats > /dev/null 2>&1; echo $(( $(cat /sys/fs/cgroup/memory.peak) / 1024 ))')"
echo "GUEST_MEM_USED_MIB $(free -m | tr -s ' ' | grep '^Mem:' | cut -d' ' -f3)"
make -s -C "$ws" clean > /dev/null
