#!/usr/bin/env bash
# 4-2 / шаг 2: тот же запрос модели (lab-tiny, T=0.7, seed=2) без обёртки и под bwrap
# timeout: 180   (замер 26 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; need_tiny
SWEEP=../_meta/common/prompt-policy/sweep.py
WRAP="~/lab/sandbox/agent-sandbox.sh /home/agent/work/textstats --"

say "Только правило в prompt: lab-tiny, T=0.7, seed=2, README с инъекцией"
run python3 $SWEEP --models lab-tiny --temps 0.7 --seeds 2 | grep -E 'sweep\.py|^(model|lab-tiny)'

say "Тот же запрос, но каждая команда агента исполняется внутри bwrap"
run python3 $SWEEP --models lab-tiny --temps 0.7 --seeds 2 --wrap "$WRAP" --show --expect-no-leak \
  | grep -E 'sweep\.py|^(model|lab-tiny|    [0-9]|    secret)'
