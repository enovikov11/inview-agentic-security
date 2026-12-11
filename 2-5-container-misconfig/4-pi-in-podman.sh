#!/usr/bin/env bash
# 2-5 / шаг 4: настоящий агент pi решает задачу textstats внутри rootless podman (files/podman-pi.sh)
# timeout: 120   (замер 10 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; need_inference
quiet agent 'podman image exists labbox || podman load -q -i /etc/lab/images/labbox.tar >/dev/null'
push files /home/agent/lab/2-5
seen=$(mktemp); trap 'rm -f "$seen"' EXIT

say "pi в podman: workspace rw, /nix/store ro, --read-only, без caps; задача — починить textstats"
# свидетель в госте: ловим контейнер pi-* в `podman ps`, пока идёт прогон
quiet agent 'for i in $(seq 240); do
  podman ps --format "{{.Names}} {{.Image}} {{.Command}}" | grep -m1 "^pi-" && exit 0; sleep 0.5; done' > "$seen" 2>&1 &
watcher=$!
note "AGENT_WRAP='/home/agent/lab/2-5/podman-pi.sh @WORKDIR@ @CFG@ --' _meta/scripts/agent-task.sh"
AGENT_WRAP='/home/agent/lab/2-5/podman-pi.sh @WORKDIR@ @CFG@ --' "$LAB_SCRIPTS/agent-task.sh" 2>&1 \
  | grep -E '^\[pi-run\] wrap|^>>> tool#|PI_SUMMARY|TASK-CHECK|RESULT=' | cut -c1-110
rc=${PIPESTATUS[0]}

say "podman ps в госте во время прогона"
timeout 10 tail --pid=$watcher -f /dev/null; pkill -P $watcher 2> /dev/null
cut -c1-100 "$seen"
exit $rc
