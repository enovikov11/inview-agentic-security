# Shared helpers for _meta/scripts/vm-*.sh and _meta/scripts/smoke-vm.sh. Sourced, not executed.
# Instance selection: LAB_VM_NAME / LAB_VM_SSH_PORT (see _meta/common/lab.env). Each instance has its own
# runtime dir $LAB_VM_DIR/run/$LAB_VM_NAME with: root.qcow2 (writable disk), store.img (erofs /nix/store,
# rebuilt at every start), qemu.pid, serial.log, qemu.log, qmp.sock, ssh_port.
# shellcheck shell=bash

LAB_SCRIPTS=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../common/lab.env
. "$LAB_SCRIPTS/../common/lab.env"
export PATH="$PATH:/usr/bin"

LAB_LOGS=${LAB_LOGS:-$LAB_DATA/logs}
VM_RESULT=$LAB_VM_DIR/result-guest          # nix build .#guest-vm (runner script + system toplevel)
VM_TOOLS=$LAB_VM_DIR/tools                  # host-side tools (ssh, socat, qemu-img) pinned by the flake
VM_KEY=$LAB_VM_DIR/keys/lab_ed25519         # lab-only key; the public half is passed via fw_cfg
VM_RUN=$LAB_VM_DIR/run/$LAB_VM_NAME
VM_DISK=$VM_RUN/root.qcow2
VM_PIDFILE=$VM_RUN/qemu.pid
VM_SERIAL=$VM_RUN/serial.log
VM_QEMU_LOG=$VM_RUN/qemu.log
VM_QMP=$VM_RUN/qmp.sock

[[ $LAB_VM_NAME =~ ^[A-Za-z0-9_-]{1,32}$ ]] || { echo "bad LAB_VM_NAME '$LAB_VM_NAME' (allowed: [A-Za-z0-9_-]{1,32})" >&2; exit 2; }
[[ $LAB_VM_SSH_PORT =~ ^[0-9]+$ ]] || { echo "bad LAB_VM_SSH_PORT '$LAB_VM_SSH_PORT'" >&2; exit 2; }
[ -d "$VM_TOOLS/bin" ] && PATH="$VM_TOOLS/bin:$PATH"

# The SSH port of a running instance is the one it was started with, whatever the caller's env says.
if [ -s "$VM_RUN/ssh_port" ] && [ -z "${VM_IGNORE_SAVED_PORT:-}" ]; then
  LAB_VM_SSH_PORT=$(cat "$VM_RUN/ssh_port")
fi

VM_SSH_OPTS=(
  -F /dev/null -i "$VM_KEY" -p "$LAB_VM_SSH_PORT"
  -o IdentitiesOnly=yes -o IdentityAgent=none
  -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
  -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=10 -o LogLevel=ERROR
)

# Print the QEMU pid of this instance if it is running (pid file + process really is our QEMU).
vm_pid() {
  local pid
  [ -s "$VM_PIDFILE" ] || return 1
  pid=$(cat "$VM_PIDFILE")
  [[ $pid =~ ^[0-9]+$ ]] && [ -r "/proc/$pid/cmdline" ] || return 1
  tr '\0' ' ' < "/proc/$pid/cmdline" | grep -qF -- "$VM_RUN/" || return 1
  echo "$pid"
}

# Is something listening on 127.0.0.1:$1 ?
port_busy() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

vm_ssh_ok() { ssh "${VM_SSH_OPTS[@]}" -o ConnectTimeout=2 root@127.0.0.1 true 2>/dev/null; }
