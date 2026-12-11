#!/usr/bin/env bash
# 3-1 / шаг 2: настоящий агент pi чинит textstats целиком внутри sandbox; судья тоже запускается в sandbox
# timeout: 120   (замер 9 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_inference
fresh_fixtures
push "$LAB_COMMON/sandbox/agent-sandbox.sh" /home/agent/lab/sandbox/agent-sandbox.sh
push "$LAB_COMMON/agent" /home/agent/agent
push "$LAB_FIXTURES/TASK.md" /home/agent/lab/TASK.md
quiet agent 'rm -rf ~/lab/pristine && cp -r ~/work/textstats ~/lab/pristine'   # эталон для судьи

say "1. pi в sandbox: процесс pi и его bash/read/edit/write видят только workspace"
note "--net нужен только для inference (10.0.2.100:8080); --rw @CFG@ — одноразовый конфиг pi"
guest agent 'WRAP="$HOME/lab/sandbox/agent-sandbox.sh --net --rw @CFG@ @WORKDIR@ --" \
  ~/agent/pi-run.sh ~/work/textstats ~/lab/TASK.md /tmp/pi-3-1.log > /dev/null
grep -E "^\[pi-run\] wrap|^>>> tool" /tmp/pi-3-1.log | cut -c1-120 | head -n 14
grep -oE "^PI_SUMMARY .* stop=[a-z]+|PI_EXIT=[0-9]+ wall=[0-9.]+s" /tmp/pi-3-1.log' || true

say "2. судья (сборка + тесты на эталонных tests/) — тоже в sandbox: он исполняет код агента"
guest agent 'cd ~/work/textstats
~/lab/sandbox/agent-sandbox.sh --ro ~/agent --ro ~/lab/pristine . -- \
  ~/agent/task-check.sh . ~/lab/pristine | grep -E "^[+-] |TASK-CHECK"'
