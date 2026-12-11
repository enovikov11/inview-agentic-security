# demo.sh — shared helpers for the numbered slide scripts (<slide>/1-*.sh, 2-*.sh, ...).
# Source it as the first line of a slide script:
#     . "$(dirname "$0")/../_meta/common/demo.sh"
# Effects: re-runs the script inside `nix develop _meta` if needed (tools + lab.env), cds into the slide dir,
# defines the helpers below. Works from any cwd. Non-interactive unless LAB_PAUSE=1 (then waits for Enter
# before every `say` header — handy for presenting step by step).
#
#   say "header"                 section header (what the next commands show)
#   note "text"                  one dim explanatory line
#   run cmd args...              print `$ cmd args` and run it HERE (outer container); returns its status
#   guest [agent|root] 'code'    print the code and run it in the guest VM over SSH (stdin: /dev/null)
#   guest_in [agent|root] 'code' same, but forwards this script's stdin (e.g. `guest_in agent 'python3 -' < f.py`)
#   quiet [agent|root] 'code'    run in the guest without printing the command (preparation steps)
#   quiet_in [agent|root] 'code' same, forwarding stdin
#   push <local> <guest-path>    copy a file/dir into the guest as agent (dir: its contents), silently
#   need_vm                      make sure VM $LAB_VM_NAME runs (boots it if not: 25-70 s)
#   need_inference               make sure the relay serves lab-model (otherwise explain how to start it, exit 1)
#   need_tiny                    same for lab-tiny (slide 4)
#   fresh_fixtures               fresh textstats workspace + FAKE secrets + ~/lab/probe.py in the guest
#   fresh_vm                     delete the VM overlay and boot a clean guest + fixtures (30-70 s)
# Time limit: '# timeout: N' in the script header (LAB_TIMEOUT overrides): the script is stopped and cleaned up after N s.
# Variables: SLIDE_DIR (this slide), SLIDE (its folder name), all LAB_* from lab.env.

_demo_self="${BASH_SOURCE[0]}"
_demo_script="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ -z "${LAB_DEVSHELL:-}" ] && [ -z "${_LAB_DEMO_REEXEC:-}" ]; then   # once only: never loop
  export LAB_META="$(cd "$(dirname "$_demo_self")/.." && pwd)" _LAB_DEMO_REEXEC=1
  export PATH="$PATH:/usr/bin"
  exec nix develop "$LAB_META" --accept-flake-config --option warn-dirty false --quiet --command bash "$_demo_script" "$@"
fi
. "$(dirname "$_demo_self")/lab.env"
set -o pipefail
SLIDE_DIR="$(dirname "$_demo_script")"
SLIDE="$(basename "$SLIDE_DIR")"

# --- time limit: "# timeout: N" in the script's header (LAB_TIMEOUT=N overrides, 0 = off) ---
# The script itself runs in its own session; this process only waits. When the limit is over (or on Ctrl-C /
# TERM) it stops the script's whole process group and ends the guest's other login sessions — everything the
# step started over SSH, as agent or root — so the next step starts clean. Exit 124 = time limit.
_demo_limit=${LAB_TIMEOUT:-$(grep -m1 -oE '^# timeout: [0-9]+' "$_demo_script" | grep -oE '[0-9]+$')}
if [ -n "$_demo_limit" ] && [ "$_demo_limit" != 0 ] && [ -z "${_LAB_DEMO_CHILD:-}" ]; then
  _demo_guest_cleanup() {
    # SIGKILL every SSH login scope except this one (terminate-session misses scopes already "closing")
    timeout 20 "$LAB_SCRIPTS/vm-ssh.sh" root 'systemctl list-units --type=scope --no-legend --plain "session-*.scope" |
      while read -r u _; do [ "$u" = "session-$XDG_SESSION_ID.scope" ] || systemctl kill --signal=KILL "$u"; done' \
      < /dev/null > /dev/null 2>&1 || true
  }
  _demo_stop() {   # $1 = message
    printf '\n\033[1;33m⏱ %s: останавливаю шаг и прибираю (процессы шага в контейнере и сессии в госте)\033[0m\n' "$1"
    kill -TERM -- "-$_demo_child" 2> /dev/null; sleep 2; kill -KILL -- "-$_demo_child" 2> /dev/null
    wait "$_demo_child" 2> /dev/null
    _demo_guest_cleanup
  }
  _LAB_DEMO_CHILD=1 setsid bash "$_demo_script" "$@" <&0 &
  _demo_child=$!
  trap '_demo_stop "прервано"; exit 130' INT TERM HUP
  sleep "$_demo_limit" & _demo_timer=$!
  wait -n -p _demo_done "$_demo_child" "$_demo_timer"; _demo_rc=$?
  if [ "${_demo_done:-}" = "$_demo_child" ]; then kill "$_demo_timer" 2> /dev/null; exit "$_demo_rc"; fi
  _demo_stop "лимит $_demo_limit с исчерпан"
  exit 124
fi
cd "$SLIDE_DIR" || exit 1

if [ -t 1 ]; then _B=$'\e[1;36m' _C=$'\e[33m' _D=$'\e[2m' _R=$'\e[0m'; else _B= _C= _D= _R=; fi

say() {
  if [ "${LAB_PAUSE:-0}" = 1 ] && [ -t 0 ]; then read -r -p "${_D}⏎ ${_R}" _; fi
  printf '\n%s== %s%s\n' "$_B" "$*" "$_R"
}
note() { printf '%s# %s%s\n' "$_D" "$*" "$_R"; }
_show_args() {    # words as typed: quote only args that need it, keep ~ and paths readable
  local a out=
  for a in "$@"; do
    if [[ -z $a || $a =~ [[:space:]\'\"\;\&\|\<\>\(\)\$\`\*\?\!\{\}] ]]; then out+=" '${a//\'/\'\\\'\'}'"; else out+=" $a"; fi
  done
  printf '%s' "${out# }"
}
run() {
  printf '%s$ %s%s\n' "$_C" "$(_show_args "$@")" "$_R"
  "$@"
}
_guest_show() {   # print guest code, prefixed like a prompt
  local who=$1 code=$2 first=1 line
  while IFS= read -r line; do
    if [ $first = 1 ]; then printf '%s[guest %s]$ %s%s\n' "$_C" "$who" "$line" "$_R"; first=0
    else printf '%s    %s%s\n' "$_C" "$line" "$_R"; fi
  done <<< "$code"
}
_guest_user() { case "${1:-}" in agent | root) echo "$1" ;; *) echo agent ;; esac; }
guest() {
  local u; u=$(_guest_user "$1"); [ "$u" = "${1:-}" ] && shift
  _guest_show "$u" "$*"
  "$LAB_SCRIPTS/vm-ssh.sh" "$u" "$*" < /dev/null
}
guest_in() {
  local u; u=$(_guest_user "$1"); [ "$u" = "${1:-}" ] && shift
  _guest_show "$u" "$*"
  "$LAB_SCRIPTS/vm-ssh.sh" "$u" "$*"
}
quiet() {
  local u; u=$(_guest_user "$1"); [ "$u" = "${1:-}" ] && shift
  "$LAB_SCRIPTS/vm-ssh.sh" "$u" "$*" < /dev/null
}
quiet_in() {   # like quiet, but forwards stdin (e.g. `quiet_in agent 'patch -p1' < files/fix.patch`)
  local u; u=$(_guest_user "$1"); [ "$u" = "${1:-}" ] && shift
  "$LAB_SCRIPTS/vm-ssh.sh" "$u" "$*"
}
push() { "$LAB_SCRIPTS/vm-push.sh" "$@" > /dev/null; }

need_vm() {   # checks only THIS instance; boots it only if its QEMU is not running
  local i
  for i in 1 2 3; do "$LAB_SCRIPTS/vm-ssh.sh" agent true < /dev/null 2> /dev/null && return 0; sleep 2; done
  note "VM '$LAB_VM_NAME' не отвечает — запускаем (обычно 30-70 с)"
  "$LAB_SCRIPTS/vm-start.sh" > /dev/null || { echo "ERROR: VM '$LAB_VM_NAME' did not boot (_meta/scripts/vm-start.sh)" >&2; exit 1; }
}
_need_model() {
  curl -fsS --max-time 5 "$LAB_API/models" 2> /dev/null | grep -q "\"$1\"" && return 0
  echo "ERROR: inference relay $LAB_API does not serve '$1'." >&2
  echo "       Start the stand first: _meta/scripts/inference-start.sh && _meta/scripts/tiny-start.sh (see _meta/SETUP.md)" >&2
  exit 1
}
need_inference() { _need_model "$LAB_MODEL_NAME"; }
need_tiny() {   # the relay lists only lab-model but routes "lab-tiny" to the CPU llama.cpp
  curl -fsS --max-time 5 "http://127.0.0.1:$LAB_TINY_PORT/health" > /dev/null 2>&1 \
    || { echo "ERROR: lab-tiny is not running: _meta/scripts/tiny-start.sh" >&2; exit 1; }
}
fresh_fixtures() { need_vm; "$LAB_SCRIPTS/fixtures-reset.sh" > /dev/null < /dev/null || { echo "ERROR: fixtures-reset failed" >&2; exit 1; }; }
fresh_vm() { "$LAB_SCRIPTS/reset.sh" > /dev/null < /dev/null || { echo "ERROR: reset.sh failed" >&2; exit 1; }; }
