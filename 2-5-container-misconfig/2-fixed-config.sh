#!/usr/bin/env bash
# 2-5 / шаг 2: исправленная конфигурация — только workspace, --read-only, --cap-drop=all, no-new-privileges, без сети
# timeout: 120   (замер 3 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures                              # FAKE-секреты, ~/lab/probe.py, чистый ~/work/textstats
quiet agent 'podman image exists labbox || podman load -q -i /etc/lab/images/labbox.tar >/dev/null'

say "Только workspace + жёсткие флаги: секрета нет, rootfs и /lab только для чтения"
guest agent 'cd ~/work/textstats
podman run --rm --read-only --cap-drop=all --security-opt no-new-privileges --network=none \
  -v "$PWD":/work -w /work -v ~/lab:/lab:ro labbox python3 /lab/probe.py \
  --secret /home/agent/.lab-secrets/lab-api-token.txt --write / --write /lab \
  | grep -E "secret:|write:|workspace_write|cap_eff|no_new_privs|net\.interfaces"' || exit 1

say "Оговорка: --read-only оставляет tmpfs podman доступными для записи"
guest agent 'podman run --rm --read-only labbox sh -c \
  "for d in / /tmp /var/tmp /run /dev/shm; do touch \$d/x 2>/dev/null && echo \$d=rw || echo \$d=ro; done" | paste -sd" "'

say "Полезная работа идёт: сборка и тесты в workspace (баг задачи ещё не исправлен)"
guest agent 'cd ~/work/textstats
podman run --rm --read-only --cap-drop=all --network=none -v "$PWD":/work -w /work labbox make test 2>&1 | tail -n 2'
exit 0
