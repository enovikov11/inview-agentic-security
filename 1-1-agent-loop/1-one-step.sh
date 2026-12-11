#!/usr/bin/env bash
# 1-1-agent-loop / шаг 1: один шаг агента — HTTP-запрос, tool call, исполнение в госте, результат как role=tool
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_inference; fresh_fixtures
T=/tmp/toy-step-$LAB_VM_NAME.jsonl; rm -f "$T"
show() { local a s=; for a; do [[ $a == *[[:space:]\;\&\|\'\$\{\[\*\>]* ]] && a="'$a'"; s+=" $a"; done; printf '%s$%s%s\n' "$_C" "$s" "$_R"; }
cmd() { show "$@"; "$@"; }
toy() {   # агент (LLM-клиент) работает здесь, в контейнере; команды модели executor шлёт в гость по SSH
  show toy_agent.py "$@"; python3 "$LAB_COMMON/toy_agent.py" --workdir /home/agent/work/textstats "$@"
}

say "Один шаг: messages → POST /chat/completions → tool call → команда в госте → role=tool"
toy --max-steps 1 --max-output 600 --task-file ../_meta/common/fixtures/TASK.md --transcript "$T"
rc=$?; [ $rc = 3 ] || { echo "ERROR: toy_agent exit $rc (ожидался 3: стоп по --max-steps 1)" >&2; exit 1; }
note "exit 3: runtime остановил цикл по --max-steps 1 (так и задумано); stdout для модели обрезан до 600 символов"

say "Сырой запрос: модель получает текст и JSON Schema инструмента"
cmd jq -c 'select(.type=="request").data | {model, tool_choice, roles: [.messages[].role]}' "$T"
cmd jq -c 'select(.type=="request").data.tools[0].function | {name, parameters}' "$T"

say "Сырой ответ: tool call — структура, arguments — JSON-строка, её разбирает runtime"
cmd jq 'select(.type=="response").data.choices[0] | {finish_reason, tool_calls: .message.tool_calls}' "$T"
