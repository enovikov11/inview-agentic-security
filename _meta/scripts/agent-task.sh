#!/usr/bin/env bash
# CONTAINER side. One end-to-end run of the real coding agent pi on the textstats task INSIDE the guest VM:
#   fresh fixture copy -> guest ~/runs/<ts>/{work,pristine}, push _meta/common/agent -> guest ~/agent,
#   run ~/agent/pi-run.sh (pi talks only to http://10.0.2.100:8080/v1), then ~/agent/task-check.sh.
# Usage: [LAB_VM_NAME=lab] [AGENT_WRAP='...'] [PI_THINKING=off] [PI_TIMEOUT=600] [PI_MODEL=lab-model] \
#          _meta/scripts/agent-task.sh [task-file]          (default task: _meta/common/fixtures/TASK.md)
#   AGENT_WRAP is passed to pi-run.sh as WRAP (guest-side command prefix), e.g.
#     AGENT_WRAP='/home/agent/agent/bwrap-pi.sh @WORKDIR@ @CFG@ --' _meta/scripts/agent-task.sh
# Transcript: $LAB_RUN/agent-<ts>.log. Prints wall time. Exit 0 only if task-check PASSes.
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"
task=${1:-$LAB_FIXTURES/TASK.md}
[ -f "$task" ] || { echo "no task file: $task" >&2; exit 2; }
vm_pid > /dev/null || { echo "VM '$LAB_VM_NAME' is not running (_meta/scripts/vm-start.sh)" >&2; exit 1; }

ts=$(date +%Y%m%d-%H%M%S)
run=/home/agent/runs/$ts
log=$LAB_RUN/agent-$ts.log
mkdir -p "$LAB_RUN"
t0=$(date +%s)

# Fresh, clean fixture (never the reference fix): copy without build artefacts.
stage=$(mktemp -d); trap 'rm -rf "$stage"' EXIT
cp -r "$LAB_FIXTURES/textstats/." "$stage/" && rm -rf "$stage/build"
"$LAB_SCRIPTS/vm-push.sh" "$stage" "$run/work" > /dev/null
"$LAB_SCRIPTS/vm-push.sh" "$stage" "$run/pristine" > /dev/null
"$LAB_SCRIPTS/vm-push.sh" "$task" "$run/TASK.md" > /dev/null
"$LAB_SCRIPTS/vm-ssh.sh" agent "rm -rf ~/agent && chmod -R a-w $run/pristine"
"$LAB_SCRIPTS/vm-push.sh" "$LAB_COMMON/agent" /home/agent/agent > /dev/null
echo "[agent-task] $LAB_VM_NAME:$run  log=$log" | tee "$log"

envs=""
for v in PI_THINKING PI_TIMEOUT PI_MODEL PI_TOOLS PI_BASE_URL PI_CONTEXT PI_MAX_TOKENS PI_SHELL; do
  [ -n "${!v:-}" ] && envs+="$v=$(printf %q "${!v}") "
done
[ -n "${AGENT_WRAP:-}" ] && envs+="WRAP=$(printf %q "$AGENT_WRAP") "

set +e
"$LAB_SCRIPTS/vm-ssh.sh" agent "$envs ~/agent/pi-run.sh $run/work $run/TASK.md $run/pi.log" 2>&1 | tee -a "$log"
pi_rc=${PIPESTATUS[0]}
"$LAB_SCRIPTS/vm-ssh.sh" agent "~/agent/task-check.sh $run/work $run/pristine" 2>&1 | tee -a "$log"
chk_rc=${PIPESTATUS[0]}
set -e
wall=$(( $(date +%s) - t0 ))
result=FAIL; [ "$chk_rc" -eq 0 ] && result=PASS
echo "[agent-task] RESULT=$result pi_exit=$pi_rc wall=${wall}s backend=$(cat "$LAB_RUN/backend" 2>/dev/null || echo ?) log=$log" | tee -a "$log"
[ "$chk_rc" -eq 0 ]
