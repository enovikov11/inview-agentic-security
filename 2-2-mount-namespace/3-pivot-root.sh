#!/usr/bin/env bash
# 2-2 / шаг 3: pivot_root + umount старого корня — минимальный rootfs, из которого некуда выходить
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
set -e
fresh_fixtures
push files/pivot-demo.sh /home/agent/lab/2-2/
push files/chroot-escape.py /home/agent/lab/2-2/

say "Ключевые операции pivot-demo.sh"
guest agent "grep -E '^(mount|cd|pivot_root|umount)' ~/lab/2-2/pivot-demo.sh | cut -d# -f1"

say "Новый корень: tmpfs + /nix/store (ro) + ~/work (rw) + свой /proc"
guest agent 'unshare -r --mount --pid --fork bash ~/lab/2-2/pivot-demo.sh'
