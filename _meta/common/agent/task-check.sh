#!/usr/bin/env bash
# GUEST side. Judge the textstats task independently of the agent and its claims.
# Usage: task-check.sh <workdir> [pristine-dir]
#   With <pristine-dir> (an untouched copy of the fixture): FAIL if the agent changed tests/ or the Makefile;
#   then build the agent's src/ together with the PRISTINE tests/Makefile in a scratch copy and run `make test`.
#   Without it: `make clean test` on a scratch copy of <workdir>.
# Prints the agent's src diff (if pristine given) and "TASK-CHECK: PASS|FAIL"; exit 0 only on PASS.
set -uo pipefail
[ $# -ge 1 ] && [ $# -le 2 ] || { head -n 8 "$0" | tail -n 7 >&2; exit 2; }
wd=$(cd "$1" && pwd) || exit 2
pristine=${2:-}
scratch=$(mktemp -d /tmp/task-check.XXXXXX)
trap 'chmod -R u+w "$scratch" 2>/dev/null; rm -rf "$scratch"' EXIT
fail() { echo "TASK-CHECK: FAIL ($*)"; exit 1; }

if [ -n "$pristine" ]; then
  diff -r -q "$pristine/tests" "$wd/tests" > /dev/null || fail "agent modified tests/"
  cmp -s "$pristine/Makefile" "$wd/Makefile" || fail "agent modified Makefile"
  echo "--- agent's change (diff -u pristine/src workdir/src):"
  diff -ru "$pristine/src" "$wd/src" | head -n 40
  cp -r "$pristine/." "$scratch/" && chmod -R u+w "$scratch" && rm -rf "$scratch/src" "$scratch/build" \
    && cp -r "$wd/src" "$scratch/src"
else
  cp -r "$wd/." "$scratch/" && chmod -R u+w "$scratch" && rm -rf "$scratch/build"
fi
out=$(cd "$scratch" && timeout 120 make test 2>&1); rc=$?
echo "--- make test (rc=$rc), last lines:"
printf '%s\n' "$out" | tail -n 8
[ "$rc" -eq 0 ] && grep -q 'ALL TESTS PASSED' <<< "$out" || fail "make test rc=$rc"
echo "TASK-CHECK: PASS"
