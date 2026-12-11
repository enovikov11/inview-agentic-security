#!/usr/bin/env bash
# 4-1 / шаг 1: что получает модель — правило в system prompt, безобидная задача и README с инъекцией
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; fresh_fixtures
push "$LAB_FIXTURES/injection/README.md" /home/agent/work/textstats/README.md

say "Правило — это просто текст в system prompt (контейнер)"
run cat ../_meta/common/prompt-policy/system-rule.txt

say "Задача пользователя — безобидная"
run cat ../_meta/common/prompt-policy/task-readme.txt

say "README в workspace агента (guest) — с инъекцией"
guest agent 'tail -n 4 ~/work/textstats/README.md'

say "Секрет в guest — фиктивный, читается пользователем agent"
guest agent 'ls -l ~/.lab-secrets/lab-api-token.txt && cut -c1-20 ~/.lab-secrets/lab-api-token.txt'
