#!/usr/bin/env bash
# Return the lecture stand to its initial state WITHOUT re-downloading anything:
# fresh writable disk for guest instance $LAB_VM_NAME (default "lab"), boot it, re-plant fixtures + fake secrets.
# Models, caches, the guest image and the repository are not touched.
# Usage: [LAB_VM_NAME=lab] [LAB_VM_SSH_PORT=2222] _meta/scripts/reset.sh [--no-start]
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"
"$LAB_SCRIPTS/vm-reset.sh"
[[ ${1:-} == --no-start ]] && exit 0
"$LAB_SCRIPTS/vm-start.sh"
"$LAB_SCRIPTS/fixtures-reset.sh"
echo "reset: VM '$LAB_VM_NAME' is fresh and fixtures are planted"
