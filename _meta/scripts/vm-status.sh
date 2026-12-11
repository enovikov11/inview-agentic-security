#!/usr/bin/env bash
# Show all guest instances under $LAB_VM_DIR/run: state, pid, SSH port/reachability, memory, disk.
# Exit status refers to instance $LAB_VM_NAME: 0 = running and SSH answers, 1 = running without SSH,
# 3 = not running.
# Usage: [LAB_VM_NAME=lab] _meta/scripts/vm-status.sh
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"

rc=3
printf '%-12s %-8s %-8s %-6s %-5s %-9s %-10s %s\n' NAME STATE PID PORT SSH QEMU_RSS ROOT_DISK UPTIME
shopt -s nullglob
for dir in "$LAB_VM_DIR"/run/*/; do
  name=$(basename "$dir")
  # Re-evaluate the helpers for each instance in a subshell.
  line=$(LAB_VM_NAME=$name LAB_VM_SSH_PORT=0 bash -c '
    . "$1/vm-lib.sh"
    disk=-; [ -e "$VM_DISK" ] && disk=$(du -h --apparent-size "$VM_DISK" | cut -f1)/$(du -h "$VM_DISK" | cut -f1)
    if pid=$(vm_pid); then
      ssh_state=no; vm_ssh_ok && ssh_state=yes
      rss=$(( $(grep VmRSS "/proc/$pid/status" 2>/dev/null | tr -s " " | cut -d" " -f2 || true) + 0 ))   # VM may exit mid-scan
      rss=$(( rss / 1024 ))M
      up=$(( $(date +%s) - $(stat -c %Y "$VM_PIDFILE") ))s
      printf "%-12s %-8s %-8s %-6s %-5s %-9s %-10s %s\n" "$LAB_VM_NAME" running "$pid" "$LAB_VM_SSH_PORT" "$ssh_state" "$rss" "$disk" "$up"
    else
      printf "%-12s %-8s %-8s %-6s %-5s %-9s %-10s %s\n" "$LAB_VM_NAME" stopped - - - - "$disk" -
    fi' _ "$LAB_SCRIPTS")
  echo "$line"
  if [ "$name" = "$LAB_VM_NAME" ]; then
    case "$line" in *" running "*" yes "*) rc=0 ;; *" running "*) rc=1 ;; esac
  fi
done
echo "(ROOT_DISK = apparent/allocated size of the writable root.qcow2; delete it with vm-reset.sh)"
exit "$rc"
