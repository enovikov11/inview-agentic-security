#!/usr/bin/env bash
# 2-2 / шаг 2: chroot — не граница: «root» в userns выходит из него за три системных вызова
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
set -e
fresh_fixtures
push files/chroot-escape.py /home/agent/lab/2-2/

say "chroot меняет корень поиска путей одного процесса; старое дерево остаётся смонтированным"
guest agent 'unshare -r python3 ~/lab/2-2/chroot-escape.py'
note "у «root» userns есть CAP_SYS_CHROOT; cwd вне корня не ограничен — '..' ведёт наружу"
