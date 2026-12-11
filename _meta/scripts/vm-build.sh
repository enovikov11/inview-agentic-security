#!/usr/bin/env bash
# Build the guest VM (_meta/nix/guest.nix -> .#guest-vm) into $LAB_VM_DIR/result-guest, plus the host-side
# tools used by the vm-* scripts into $LAB_VM_DIR/tools. Idempotent; a no-op when nothing changed.
# Usage: _meta/scripts/vm-build.sh
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"

mkdir -p "$LAB_VM_DIR" "$LAB_LOGS"
log=$LAB_LOGS/vm-build.log
nixopt=(--option max-jobs 16 --option cores 0 --print-build-logs)

{
  echo "== $(date -Is) nix build $LAB_META#guest-vm"
  nix build "${nixopt[@]}" "$LAB_META#guest-vm" -o "$VM_RESULT"
  nix build "${nixopt[@]}" "$LAB_META#nixosConfigurations.guest.config.system.build.labHostTools" -o "$VM_TOOLS"
} > >(tee -a "$log") 2>&1

echo "runner:  $(readlink -f "$VM_RESULT")/bin/run-labguest-vm"
echo "system:  $(readlink -f "$VM_RESULT/system")"
echo "closure: $(nix path-info -S "$VM_RESULT/system" | tr -s ' ' | cut -d' ' -f2 | numfmt --to=iec) (packed into the erofs store image at start)"
echo "log:     $log"
