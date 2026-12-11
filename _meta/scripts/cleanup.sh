#!/usr/bin/env bash
# Stop ONLY this lab's processes and remove ONLY its temporary files.
#  - every guest instance under $LAB_VM_DIR/run (graceful stop) and its per-instance disks
#  - inference backends + relay (_meta/scripts/inference-stop.sh all) and the CPU tiny model
#  - lab markers/transcripts in $LAB_RUN
# Kept: models ($LAB_MODELS), caches/venv ($LAB_CACHE), guest image + lab key ($LAB_VM_DIR/result-guest, keys), the repo.
# Usage: _meta/scripts/cleanup.sh [--keep-inference]
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"
for d in "$LAB_VM_DIR"/run/*/; do
  [[ -d $d ]] || continue
  n=$(basename "$d")
  LAB_VM_NAME=$n VM_IGNORE_SAVED_PORT= "$LAB_SCRIPTS/vm-stop.sh" || true
  rm -rf -- "$d"
done
if [[ ${1:-} != --keep-inference ]]; then
  "$LAB_SCRIPTS/inference-stop.sh" all || true
  "$LAB_SCRIPTS/tiny-stop.sh" || true
fi
rm -f "$LAB_RUN"/*_READY "$LAB_RUN"/FOUNDATION_DONE "$LAB_RUN"/agent-*.log
rm -rf "$LAB_RUN"/sweep-4-1
echo "cleanup done (models, caches, guest image and repo kept)"
