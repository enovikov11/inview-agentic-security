#!/usr/bin/env bash
# Generate the lab-only SSH key pair at $LAB_VM_DIR/keys/lab_ed25519 (idempotent).
# Only the PUBLIC key ever reaches a guest (QEMU -fw_cfg name=opt/lab/ssh_pubkey at every boot).
# The key is unrelated to any real credentials and never leaves $LAB_VM_DIR.
# Usage: _meta/scripts/vm-keys.sh
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"

install -d -m 0700 "$(dirname "$VM_KEY")"
if [ ! -s "$VM_KEY" ] || [ ! -s "$VM_KEY.pub" ]; then
  rm -f "$VM_KEY" "$VM_KEY.pub"
  ssh-keygen -q -t ed25519 -N '' -C "lab-vm-control" -f "$VM_KEY"
  echo "generated $VM_KEY"
fi
chmod 0600 "$VM_KEY"
ssh-keygen -l -f "$VM_KEY.pub"
