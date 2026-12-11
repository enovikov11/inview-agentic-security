#!/usr/bin/env bash
# Run every invariant of the stand and of the slides, in lecture order, with a summary.
# Infra: GPU compute, inference (+relay), VM smoke (on a separate throwaway instance "smoke").
# Slides: _meta/checks/<slide>.sh for every slide folder <repo>/[1-4]-*/ (each check runs that slide's
# numbered scripts and asserts their output) against instance $LAB_VM_NAME (default lab/2222, must be running).
# Exit status: 0 only if everything passed. Usage: _meta/scripts/smoke-all.sh [--slides-only] [slide-glob]
set -uo pipefail
. "$(dirname "$0")/../common/lab.env"
cd "$LAB_REPO"
declare -a results
run() { # name cmd...
  local name=$1; shift; local t0=$SECONDS
  echo; echo "=================== $name"
  if timeout 1200 "$@"; then results+=("PASS  $name ($((SECONDS - t0))s)"); else results+=("FAIL  $name ($((SECONDS - t0))s)"); fi
}
only=${2:-*}
if [[ ${1:-} != --slides-only ]]; then
  only=${1:-*}
  run smoke-gpu "$LAB_SCRIPTS/smoke-gpu.sh"
  run smoke-inference "$LAB_SCRIPTS/smoke-inference.sh"
  run smoke-vm env LAB_VM_NAME=smoke LAB_VM_SSH_PORT=2233 RESET=1 "$LAB_SCRIPTS/smoke-vm.sh"
fi
for d in [1-4]-*/; do
  d=${d%/}
  [[ $d == $only ]] || continue
  if [[ -x $LAB_CHECKS/$d.sh ]]; then run "$d" "$LAB_CHECKS/$d.sh"; else results+=("NOT RUN  $d (no _meta/checks/$d.sh)"); fi
done
echo; echo "=================== SUMMARY"
printf '%s\n' "${results[@]}"
! printf '%s\n' "${results[@]}" | grep -qv '^PASS'
