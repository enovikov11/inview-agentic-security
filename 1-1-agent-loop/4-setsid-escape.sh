#!/usr/bin/env bash
# 1-1-agent-loop / шаг 4: граница таймаута — процесс в новой сессии (setsid) переживает убитую команду
# timeout: 120   (замер 5 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures            # LLM не нужен: --direct отдаёт команду прямо executor-у
show() { local a s=; for a; do [[ $a == *[[:space:]\;\&\|\'\$\{\[\*\>]* ]] && a="'$a'"; s+=" $a"; done; printf '%s$%s%s\n' "$_C" "$s" "$_R"; }
toy() {   # агент (LLM-клиент) работает здесь, в контейнере; команды executor шлёт в гость по SSH
  show toy_agent.py "$@"; python3 "$LAB_COMMON/toy_agent.py" --workdir /home/agent/work/textstats "$@"
}
quiet agent 'pkill -u agent -x sleep; true'   # чистый старт при повторном запуске

say "Таймаут 3 с: sleep 60 убит, но setsid sleep 300 ушёл в свою сессию"
toy --timeout 3 --direct 'setsid sleep 300 > /dev/null 2>&1 & sleep 60'
[ $? = 124 ] || { echo "ERROR: ожидался exit_code 124" >&2; exit 1; }

say "Команда «завершилась», а процесс в госте жив"
guest agent 'pgrep -a -u agent sleep'
note "убирать такие процессы — задача runtime: cgroup (kill всей группы), свой PID ns или одноразовая VM"
quiet agent 'pkill -u agent -x sleep; true'
