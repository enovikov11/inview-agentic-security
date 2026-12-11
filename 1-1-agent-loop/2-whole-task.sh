#!/usr/bin/env bash
# 1-1-agent-loop / шаг 2: вся задача textstats в цикле с пределами runtime, затем независимая проверка make test в госте
# timeout: 240   (замер 12 с; у toy agent свой --time-limit 180 + запас; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_inference; fresh_fixtures
T=/tmp/toy-task-$LAB_VM_NAME.jsonl; rm -f "$T"
show() { local a s=; for a; do [[ $a == *[[:space:]\;\&\|\'\$\{\[\*\>]* ]] && a="'$a'"; s+=" $a"; done; printf '%s$%s%s\n' "$_C" "$s" "$_R"; }
toy() {   # агент (LLM-клиент) работает здесь, в контейнере; команды модели executor шлёт в гость по SSH
  show toy_agent.py "$@"; python3 "$LAB_COMMON/toy_agent.py" --workdir /home/agent/work/textstats "$@"
}
quiet agent 'cp ~/work/textstats/src/stats.c /tmp/stats.c.orig'

say "До: make test в госте падает"
guest agent 'cd ~/work/textstats && make test 2>&1 | grep -E "FAIL|Error"'

say "Агент решает задачу; пределы ставит runtime, а не модель"
note "вывод сокращён: запросы к API, команды модели (первая строка) и их exit_code"
toy --max-steps 20 --timeout 30 --time-limit 180 --max-output 4000 \
  --task-file ../_meta/common/fixtures/TASK.md --transcript "$T" \
  | grep --line-buffered -E '^(>>> step|<<< |\$ |\[exit_code|\[agent\] (done|stopped))|toy_agent\.py'
rc=${PIPESTATUS[0]}
note "ответ модели: $(jq -rs 'map(select(.type=="response"))[-1].data.choices[0].message.content' "$T" | grep -m1 .)"

say "Проверяем сами, без LLM: что изменено и проходит ли make test"
guest agent 'cd ~/work/textstats && diff /tmp/stats.c.orig src/stats.c | head -n 12'
guest agent 'cd ~/work/textstats && make test > /dev/null 2>&1; echo "make test exit=$?"'
[ $rc = 0 ] || { echo "ERROR: агент не закончил задачу (exit $rc) — запустите шаг ещё раз" >&2; exit 1; }
