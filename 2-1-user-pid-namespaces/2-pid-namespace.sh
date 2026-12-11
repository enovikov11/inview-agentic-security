#!/usr/bin/env bash
# 2-1 / шаг 2: pid namespace — свой PID 1, но ps читает тот /proc, который смонтирован
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
set -e
need_vm

say "Новый pid namespace: наш процесс — PID 1"
guest agent "unshare -r --pid --fork sh -c 'echo мой PID: \$\$'"

say "…но /proc старый: ps видит процессы всего гостя"
guest agent 'unshare -r --pid --fork ps -o pid,comm -p 1'
guest agent "unshare -r --pid --fork sh -c 'ps -e --no-headers | wc -l'"
note "procfs смонтирован для pid ns гостя: две картины мира в одном процессе"

say "--mount-proc: свой mount ns + свежий /proc — видны только свои процессы"
guest agent 'unshare -r --pid --fork --mount-proc ps -ef'
