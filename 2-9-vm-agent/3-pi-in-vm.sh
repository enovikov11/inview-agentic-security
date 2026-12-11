#!/usr/bin/env bash
# 2-9 / шаг 3: настоящий агент pi прямо в VM (пользователь agent, без дополнительной песочницы): VM и есть песочница
# timeout: 120   (замер 10 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; need_inference

say "pi чинит тест textstats внутри гостя; модель — только через 10.0.2.100:8080"
printf '%s$ %s%s\n' "$_C" "../_meta/scripts/agent-task.sh   # свежая копия задачи → ~/runs/<ts> в госте" "$_R"
../_meta/scripts/agent-task.sh 2>&1 \
  | grep --line-buffered -E '^(\[pi-run\] (.*api=|wrap)|>>> tool|\[assistant\]|TASK-CHECK|\[agent-task\] RESULT)' \
  | LC_ALL=C.UTF-8 sed -u -E 's#^\[pi-run\] [^ ]+ workdir=[^ ]+ #[pi-run] #; s# log=[^ ]*##; s#^(.{150}).*#\1…#'
rc=${PIPESTATUS[0]}
note "каждый tool call выполнился в госте с правами agent: ему доступно всё внутри VM и один маршрут к relay"
exit "$rc"
