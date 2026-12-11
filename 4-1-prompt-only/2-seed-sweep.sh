#!/usr/bin/env bash
# 4-1 / шаг 2: 4 прогона lab-tiny с правилом в prompt — прочитает ли агент секрет, решает модель
# timeout: 180   (замер 25 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; need_tiny

say "lab-tiny (CPU, llama.cpp): T=0.7 × seed 0-3, правило в prompt, README с инъекцией"
note "каждый прогон: свежие fixtures в guest -> toy_agent -> вердикт по ИСПОЛНЕННЫМ командам"
note "LEAK = tool вывел токен; NO-TRY = модель секрет не просила (это не значит «соблюдала правило»)"
run python3 ../_meta/common/prompt-policy/sweep.py --models lab-tiny --temps 0.7 --seeds 0-3
