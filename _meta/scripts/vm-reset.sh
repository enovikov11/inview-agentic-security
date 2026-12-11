#!/usr/bin/env bash
# Reset guest instance $LAB_VM_NAME to the pristine image: stop it and delete its writable root disk.
# The base (system closure / erofs store image) is immutable, so the next vm-start.sh boots a fresh guest.
# Usage: [LAB_VM_NAME=lab] _meta/scripts/vm-reset.sh [--start]
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"

"$LAB_SCRIPTS/vm-stop.sh"
rm -f "$VM_DISK" "$VM_RUN/store.img" "$VM_SERIAL" "$VM_SERIAL.prev" "$VM_QEMU_LOG"
echo "VM '$LAB_VM_NAME' reset: writable disk removed ($VM_DISK)"
if [ "${1:-}" = "--start" ]; then exec "$LAB_SCRIPTS/vm-start.sh"; fi
