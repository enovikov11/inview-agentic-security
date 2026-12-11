#!/usr/bin/env bash
# 2-7 / шаг 2: настоящий агент pi целиком под фильтром — фильтр рвёт и его канал к модели
# timeout: 120   (замер 9 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; need_inference; fresh_fixtures
push "$LAB_COMMON/seccomp" /home/agent/seccomp
quiet 'make -s -C ~/seccomp' > /dev/null || { echo "ERROR: make in guest ~/seccomp failed" >&2; exit 1; }
quiet 'rm -rf ~/agent'; push "$LAB_COMMON/agent" /home/agent/agent
push "$LAB_FIXTURES/TASK.md" /home/agent/work/TASK.md

say "pi (node) и его tools — всё под seccomp-run --deny-inet"
guest agent 'WRAP="$HOME/seccomp/seccomp-run -q --deny-inet --" PI_TIMEOUT=90 \
  ~/agent/pi-run.sh ~/work/textstats ~/work/TASK.md /tmp/s27-whole.log > /dev/null; echo "PI_EXIT=$?"'
guest agent 'grep -E "connect EPERM|^PI_SUMMARY" /tmp/s27-whole.log | cut -c1-100 | uniq'
note "HTTP к inference — тоже socket(AF_INET): агент не получил ни одного ответа модели"
