# lib.sh — shared helpers for _meta/checks/<slide>.sh (one automated check per slide folder).
# A check runs the slide's own numbered scripts (exactly what the lecturer runs), asserts their output,
# and may add deeper invariants. Non-interactive; every step has a timeout. Exit 0 = PASS, 1 = FAIL.
#     . "$(dirname "$0")/lib.sh"            # slide = basename of the check file without .sh
#     step 1                                 # run <slide>/1-*.sh -> $OUT (stdout+stderr, no colors), $RC
#     step_retry 2                           # same, one retry for steps driven by a nondeterministic model
#     expect "what" 'ERE' "$OUT"             # PASS if the text matches the extended regex
#     expect_not "what" 'ERE' "$OUT"         # PASS if it does not
#     ok "what" / bad "what" "detail"        # record a result computed by your own logic
#     g [agent|root] 'code'                  # run in the guest silently, print its output (for assertions)
#     finish                                 # print "CHECK <slide>: PASS|FAIL" and exit
# Env: LAB_VM_NAME / LAB_VM_SSH_PORT select the VM instance (default lab/2222).
#      CHECK_FRESH_VM=1 -> delete the overlay and boot a clean guest first (reset.sh).
_chk_self="${BASH_SOURCE[0]}"
_chk_script="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ -z "${LAB_DEVSHELL:-}" ] && [ -z "${_LAB_DEMO_REEXEC:-}" ]; then
  export LAB_META="$(cd "$(dirname "$_chk_self")/.." && pwd)" _LAB_DEMO_REEXEC=1
  export PATH="$PATH:/usr/bin"
  exec nix develop "$LAB_META" --accept-flake-config --option warn-dirty false --quiet --command bash "$_chk_script" "$@"
fi
. "$(dirname "$_chk_self")/../common/lab.env"
set -uo pipefail
SLIDE="$(basename "$_chk_script" .sh)"
SLIDE_DIR="$LAB_REPO/$SLIDE"
[ -d "$SLIDE_DIR" ] || { echo "FAIL  no slide folder $SLIDE_DIR"; echo "CHECK $SLIDE: FAIL"; exit 1; }
# the saved port of a running instance wins (same rule as _meta/scripts/vm-lib.sh)
[ -s "$LAB_VM_DIR/run/$LAB_VM_NAME/ssh_port" ] && LAB_VM_SSH_PORT=$(cat "$LAB_VM_DIR/run/$LAB_VM_NAME/ssh_port")
export LAB_VM_NAME LAB_VM_SSH_PORT
_fails=0 _passes=0
ok()  { _passes=$((_passes + 1)); echo "PASS  $1"; }
bad() { _fails=$((_fails + 1)); echo "FAIL  $1${2:+  [$2]}"; }
expect()     { if grep -Eq -- "$2" <<< "$3"; then ok "$1"; else bad "$1" "no match for /$2/"; fi; }
expect_not() { if grep -Eq -- "$2" <<< "$3"; then bad "$1" "unexpected /$2/"; else ok "$1"; fi; }
g() {
  local u=agent; case "${1:-}" in agent | root) u=$1; shift ;; esac
  timeout 300 "$LAB_SCRIPTS/vm-ssh.sh" "$u" "$*" < /dev/null 2>&1
}
step() {   # step N [timeout-seconds]: run the slide's N-*.sh
  local n=$1 t=${2:-600} f
  f=$(ls "$SLIDE_DIR"/"$n"-*.sh 2> /dev/null | head -n 1)
  if [ -z "$f" ]; then OUT="" RC=127; bad "step $n: no $SLIDE/$n-*.sh"; return 1; fi
  local t0=$SECONDS
  OUT=$(timeout "$t" "$f" < /dev/null 2>&1); RC=$?
  if [ $RC -eq 0 ]; then ok "step $n: $(basename "$f") exit 0 ($((SECONDS - t0))s)"
  else bad "step $n: $(basename "$f") exit $RC ($((SECONDS - t0))s)" "$(tail -n 3 <<< "$OUT" | tr '\n' ' ')"; fi
  return $RC
}
step_retry() {   # step_retry N [timeout]: for LLM-driven steps — one retry, only the last attempt counts
  step "$@" && return 0
  _fails=$((_fails - 1)); echo "INFO  step $1: retrying once (model nondeterminism)"
  step "$@"
}
finish() {
  echo "CHECK $SLIDE: $([ $_fails -eq 0 ] && echo PASS || echo FAIL) ($_passes passed, $_fails failed)"
  [ $_fails -eq 0 ]; exit $?
}
if [ "${CHECK_FRESH_VM:-0}" = 1 ]; then "$LAB_SCRIPTS/reset.sh" > /dev/null < /dev/null || bad "reset.sh (fresh VM)"; fi
