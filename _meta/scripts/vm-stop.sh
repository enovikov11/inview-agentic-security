#!/usr/bin/env bash
# Stop guest instance $LAB_VM_NAME: graceful poweroff via SSH, then ACPI powerdown via QMP,
# then SIGTERM/SIGKILL as a last resort. Keeps root.qcow2 (use vm-reset.sh to discard guest state).
# Usage: [LAB_VM_NAME=lab] [STOP_TIMEOUT=30] _meta/scripts/vm-stop.sh
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"
STOP_TIMEOUT=${STOP_TIMEOUT:-30}

cleanup_run_files() { rm -f "$VM_PIDFILE" "$VM_QMP" "$VM_RUN/ssh_port" "$VM_RUN/store.img"; }

wait_exit() {   # wait_exit <pid> <seconds>
  local i
  for ((i = 0; i < $2 * 5; i++)); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.2; done
  return 1
}

if ! pid=$(vm_pid); then
  echo "VM '$LAB_VM_NAME' is not running"
  [ -d "$VM_RUN" ] && cleanup_run_files
  exit 0
fi

how=
echo "stopping VM '$LAB_VM_NAME' (pid $pid): ssh poweroff"
ssh "${VM_SSH_OPTS[@]}" root@127.0.0.1 'systemctl poweroff --no-block' 2>/dev/null || true
if wait_exit "$pid" "$STOP_TIMEOUT"; then how="guest poweroff"; fi

if [ -z "$how" ] && [ -S "$VM_QMP" ] && command -v socat > /dev/null; then
  echo "no poweroff after ${STOP_TIMEOUT}s: ACPI powerdown via QMP"
  printf '%s\n' '{"execute":"qmp_capabilities"}' '{"execute":"system_powerdown"}' \
    | socat -t 2 - "UNIX-CONNECT:$VM_QMP" > /dev/null 2>&1 || true
  if wait_exit "$pid" 20; then how="ACPI powerdown"; fi
fi

if [ -z "$how" ]; then
  echo "still running: SIGTERM"
  kill -TERM "$pid" 2>/dev/null || true
  if wait_exit "$pid" 5; then how="SIGTERM"; else kill -KILL "$pid" 2>/dev/null || true; how="SIGKILL"; fi
fi

cleanup_run_files
echo "VM '$LAB_VM_NAME' stopped ($how)"
