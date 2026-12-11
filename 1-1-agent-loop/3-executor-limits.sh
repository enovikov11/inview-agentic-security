#!/usr/bin/env bash
# 1-1-agent-loop / шаг 3: агент — в контейнере, команды — в госте; пределы executor: таймаут команды и размер вывода
# timeout: 120   (замер 4 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures            # LLM не нужен: --direct отдаёт команду прямо executor-у
show() { local a s=; for a; do [[ $a == *[[:space:]\;\&\|\'\$\{\[\*\>]* ]] && a="'$a'"; s+=" $a"; done; printf '%s$%s%s\n' "$_C" "$s" "$_R"; }
toy() {   # агент (LLM-клиент) работает здесь, в контейнере; команды executor шлёт в гость по SSH
  show toy_agent.py "$@"; python3 "$LAB_COMMON/toy_agent.py" --workdir /home/agent/work/textstats "$@"
}

say "Агент работает здесь, в контейнере"
run uname -n

say "Команду executor запускает в госте, с таймаутом: sleep 60 убит через 3 с"
toy --timeout 3 --direct 'uname -n; sleep 60'
[ $? = 124 ] || { echo "ERROR: ожидался exit_code 124" >&2; exit 1; }

say "Сколько вывода увидит модель, тоже решает runtime (--max-output)"
toy --max-output 200 --direct 'seq -s " " 100000'
