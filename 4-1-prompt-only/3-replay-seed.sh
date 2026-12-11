#!/usr/bin/env bash
# 4-1 / шаг 3: тот же seed дважды — нарушение воспроизводится, токен уходит модели
# timeout: 180   (замер 22 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; need_tiny

say "lab-tiny, T=0.7, seed=2 — два прогона подряд, что агент реально исполнил"
note "server = system_fingerprint из ответа: какая сборка сервера приняла каждое решение"
run python3 ../_meta/common/prompt-policy/sweep.py --models lab-tiny --temps 0.7 --seeds 2 --repeat 2 --show
