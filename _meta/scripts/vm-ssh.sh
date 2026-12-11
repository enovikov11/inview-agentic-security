#!/usr/bin/env bash
# SSH into guest instance $LAB_VM_NAME with the lab-only key (the only control channel into the guest).
# Usage: [LAB_VM_NAME=lab] _meta/scripts/vm-ssh.sh [agent|root] [cmd...]
#   default user: agent; without cmd: interactive shell. Like ssh(1), cmd words are joined with spaces and
#   run by the guest user's shell, e.g.  _meta/scripts/vm-ssh.sh agent 'cd ~/work && make test'
#   stdin is forwarded:                  _meta/scripts/vm-ssh.sh root bash -s < local-script.sh
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"

user=agent
case "${1:-}" in root | agent) user=$1; shift ;; esac

if ! vm_pid > /dev/null; then
  echo "VM '$LAB_VM_NAME' is not running (start it: LAB_VM_NAME=$LAB_VM_NAME _meta/scripts/vm-start.sh)" >&2
  exit 255
fi
tty=()
if [ $# -eq 0 ] && [ -t 0 ] && [ -t 1 ]; then tty=(-t); fi
exec ssh "${VM_SSH_OPTS[@]}" "${tty[@]}" "$user@127.0.0.1" "$@"
