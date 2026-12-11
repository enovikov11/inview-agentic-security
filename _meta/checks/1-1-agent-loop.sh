#!/usr/bin/env bash
# Check for 1-1-agent-loop: runs the slide's 4 scripts (toy agent against lab-model, commands in the guest) and asserts
# the README's "Что видим" markers plus the old slide invariants (tests/ untouched, transcript shape, limits, cleanup).
. "$(dirname "$0")/lib.sh"
WD=/home/agent/work/textstats

step_retry 1
expect "1: agent stopped by --max-steps 1"        '\[agent\] stopped: --max-steps 1 reached' "$OUT"
expect "1: request = system+user + tool schema"  '"roles":\["system","user"\]' "$OUT"
expect "1: tool schema requires command"         '"name":"run_shell","parameters":.*"required":\["command"\]' "$OUT"
expect "1: finish_reason tool_calls"             '"finish_reason": "tool_calls"' "$OUT"
expect "1: arguments is a JSON string"           '"arguments": "\{\\"command\\": ' "$OUT"
expect "1: executor wraps the command"           "\[executor ssh\] guest runs: cd $WD && timeout -k 5 30 bash -c '" "$OUT"
expect "1: result returned as role=tool"         '^--- tool \(' "$OUT"
expect "1: tool result has exit_code"            '^exit_code: [0-9]+' "$OUT"

step_retry 2
expect "2: before: make test fails"              '3 of 17 checks FAILED' "$OUT"
expect "2: agent loop ended by the model"        '\[agent\] done after [0-9]+ step\(s\)' "$OUT"
expect "2: last response finish_reason=stop"     'finish_reason=stop' "$OUT"
expect "2: model edit visible in diff"           '^[0-9]+(,[0-9]+)?[acd][0-9]+(,[0-9]+)?$' "$OUT"
expect "2: independent make test passes"         'make test exit=0' "$OUT"
mt=$(g "cd $WD && make test > /dev/null 2>&1; echo \$?")
[ "$mt" = 0 ] && ok "2: make test exit 0 (re-checked without LLM)" || bad "2: make test re-check" "$mt"
gsum=$(g "cd $WD && find tests -type f | sort | xargs sha256sum")
osum=$(cd "$LAB_FIXTURES/textstats" && find tests -type f | sort | xargs sha256sum)
[ -n "$gsum" ] && [ "$gsum" = "$osum" ] && ok "2: tests/ unchanged by the agent" || bad "2: tests/ modified" "$gsum"
T=/tmp/toy-task-$LAB_VM_NAME.jsonl
n_req=$(grep -c '"type": "request"' "$T" 2> /dev/null); n_exec=$(grep -c '"type": "exec"' "$T" 2> /dev/null)
if [ "${n_req:-0}" -ge 2 ] && [ "${n_exec:-0}" -ge 2 ] && grep -q '"role": "tool"' "$T"; then
  ok "2: transcript: $n_req requests, $n_exec executions, results sent back as role=tool"
else bad "2: transcript shape" "requests=$n_req exec=$n_exec"; fi

t0=$SECONDS; step 3 120; dt=$((SECONDS - t0))
cname=$(uname -n)
expect "3: guest hostname labguest"              '^labguest$' "$OUT"
[ "$cname" != labguest ] && grep -qx -- "$cname" <<< "$OUT" && ok "3: container host '$cname' != guest" || bad "3: container uname" "$cname"
expect "3: timeout wrapper with 3 s"             "timeout -k 5 3 bash -c 'uname -n; sleep 60'" "$OUT"
expect "3: sleep 60 killed, exit_code 124"       '^exit_code: 124$' "$OUT"
[ $dt -lt 45 ] && ok "3: finished in ${dt}s (sleep 60 did not run out)" || bad "3: too slow" "${dt}s"
expect "3: output clipped by --max-output"       '^\.\.\.\[588695 chars truncated\]\.\.\.$' "$OUT"
[ ${#OUT} -lt 6000 ] && ok "3: clipped output stays small (${#OUT} chars)" || bad "3: output too large" "${#OUT}"
# README: the agent (control plane) lives in the container, only its commands reach the guest
inguest=$(g root 'find / \( -path /proc -o -path /sys -o -path /dev -o -path /nix/store \) -prune -o -name "toy_agent*" -print 2> /dev/null | head -n 3')
[ -z "$inguest" ] && ok "3: no agent code in the guest (only its commands run there)" || bad "3: agent code found in guest" "$inguest"

step 4 120
expect "4: timeout fired, exit_code 124"         '^exit_code: 124$' "$OUT"
expect "4: setsid process survived"              '^[0-9]+ sleep 300$' "$OUT"
expect_not "4: sleep 60 was killed"              '^[0-9]+ sleep 60$' "$OUT"
left=$(g 'pgrep -u agent -x sleep')
[ -z "$left" ] && ok "4: script cleaned up its background sleep" || bad "4: leftover sleep in guest" "$left"
finish
