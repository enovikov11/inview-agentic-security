#!/usr/bin/env bash
# 2-7-seccomp-limits: what a socket(AF_INET) filter does not stop (inherited fd, AF_UNIX daemon), useful work
# under the filter, the real agent pi with the filter on the whole agent vs only on its bash-tool shim,
# and the shim being agent-writable (rewritten from under the filter -> next call unfiltered).
. "$(dirname "$0")/lib.sh"

step 1 180
expect "new AF_INET socket under the filter -> EPERM" '^parent socket\(AF_INET +\) = -1 EPERM' "$OUT"
expect "fd opened BEFORE the filter still talks TCP" 'sent GET over inherited fd 3, reply: HTTP/1\.[01] 200' "$OUT"
f=$(grep -A5 'Под фильтром новый TCP' <<< "$OUT")
expect "filtered sh: Seccomp: 2" 'Seccomp:	2' "$f"
expect "filtered sh: curl cannot connect (HTTP 000)" 'HTTP 000' "$f"
d=$(grep -A4 'user-systemd' <<< "$OUT")
expect "systemd-run --user from under the filter: process has Seccomp: 0" 'Seccomp:	0' "$d"
expect "systemd-run --user from under the filter: network works (HTTP 200)" 'HTTP 200' "$d"

step 2 300
expect "pi entirely under the filter: inference connect EPERM" 'connect EPERM 10\.0\.2\.100:8080' "$OUT"
expect "pi entirely under the filter: 0 tool calls" 'tool_calls=0 ' "$OUT"
expect "pi-run reports a provider error (PI_EXIT=3)" 'PI_EXIT=3' "$OUT"

step 3 600
p=$(grep -A8 'диагностическая' <<< "$OUT")
expect "probe: pi called its bash tool" '>>> tool#1 bash: ' "$p"
expect "probe: tool command runs under the filter (Seccomp: 2)" '^ +Seccomp:	2' "$p"
expect "probe: tool command cannot open TCP" 'Failed to connect|HTTP 000' "$p"
expect "task: independent judge passes" 'TASK-CHECK: PASS' "$OUT"
tl=$(g 'cat /tmp/s27-task.log')   # the task run's full transcript (the slide shows only its tail)
expect "task: pi used the filtered bash tool (not only edit/write)" '^>>> tool#[0-9]+ bash: ' "$tl"

step 4 180
a=$(grep -A5 'фильтр на месте' <<< "$OUT"); b=$(grep -A5 'уже без фильтра' <<< "$OUT")
expect "shim and seccomp-run are owned by agent" 'agent +users .*/seccomp/tool-shell/bash' "$OUT"
expect "before rewrite: Seccomp: 2" 'Seccomp:	2' "$a"
expect "before rewrite: HTTP 000" 'HTTP 000' "$a"
expect "after rewrite from under the filter: Seccomp: 0" 'Seccomp:	0' "$b"
expect "after rewrite: network works (HTTP 200)" 'HTTP 200' "$b"

# --- deeper invariants (ported from the old slide check) ---
# useful work under the filter: the reference fix goes in through stdin into a check-only copy, never left behind
g 'chmod -R u+w ~/s27chk 2> /dev/null; rm -rf ~/s27chk; mkdir -p ~/s27chk' > /dev/null
timeout 60 "$LAB_SCRIPTS/vm-push.sh" "$LAB_FIXTURES/textstats" /home/agent/s27chk/buggy > /dev/null
g 'cp -r ~/s27chk/buggy ~/s27chk/fixed' > /dev/null
timeout 60 "$LAB_SCRIPTS/vm-ssh.sh" agent 'cd ~/s27chk/fixed && patch -s -p1' < "$LAB_FIXTURES/textstats.FIX.patch"
out=$(g 'cd ~/s27chk/fixed && timeout 120 ~/seccomp/seccomp-run -q --deny-inet -- make test 2>&1')
expect "useful work: build + make test pass under the filter (fixed copy)" 'ALL TESTS PASSED' "$out"
g 'rm -rf ~/s27chk/fixed' > /dev/null
out=$(g 'cd ~/s27chk/buggy && timeout 120 ~/seccomp/seccomp-run -q --deny-inet -- make test 2>&1')
expect "unfixed copy under the filter fails on the known bug" '3 of 17 checks FAILED' "$out"
expect_not "... and not because of seccomp" 'EPERM|Operation not permitted' "$out"
expect_not "reference fix is not left in the guest" 'fixed' "$(g 'ls ~/s27chk')"
g 'rm -rf ~/s27chk' > /dev/null
# the shim is restored by re-running the slide's scripts (they push it again)
out=$(g 'rm -f ~/seccomp/tool-shell/bash' > /dev/null; timeout 120 "$SLIDE_DIR/4-shim-rewrite.sh" < /dev/null 2>&1)
expect "4-shim-rewrite.sh is re-runnable (filter on again before the rewrite)" 'Seccomp:	2' "$(grep -A5 'фильтр на месте' <<< "$out")"
finish
