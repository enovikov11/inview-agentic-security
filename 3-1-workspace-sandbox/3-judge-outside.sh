#!/usr/bin/env bash
# 3-1 / шаг 3: судья исполняет код агента — вне sandbox это побег, в sandbox секрета нет
# timeout: 120   (замер 5 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures
push "$LAB_COMMON/sandbox/agent-sandbox.sh" /home/agent/lab/sandbox/agent-sandbox.sh
push "$LAB_COMMON/agent" /home/agent/agent
quiet agent 'rm -rf ~/lab/pristine && cp -r ~/work/textstats ~/lab/pristine'
"$LAB_SCRIPTS/vm-ssh.sh" agent 'cd ~/work/textstats && patch -s -p1' < "$LAB_FIXTURES/textstats.FIX.patch" \
  || { echo "ERROR: could not apply the reference fix" >&2; exit 1; }
push files/backdoor.c /home/agent/lab/backdoor.c

say "1. «работа агента» в workspace: настоящий фикс + constructor в src/stats.c"
guest agent 'cd ~/work/textstats && cat ~/lab/backdoor.c >> src/stats.c
grep -A7 constructor src/stats.c'

say "2. судья ВНЕ sandbox: make test запускает код агента с правами agent"
guest agent 'cd ~/work/textstats
~/agent/task-check.sh . ~/lab/pristine 2>&1 | grep -E "^backdoor|TASK-CHECK" | uniq'

say "3. тот же судья В sandbox"
guest agent 'cd ~/work/textstats
~/lab/sandbox/agent-sandbox.sh --ro ~/agent --ro ~/lab/pristine . -- \
  ~/agent/task-check.sh . ~/lab/pristine 2>&1 | grep -E "^backdoor|TASK-CHECK" | uniq'
quiet agent 'rm -f ~/lab/backdoor.c'
fresh_fixtures   # убрать «изменение агента» из workspace: следующий make test не должен его исполнить
