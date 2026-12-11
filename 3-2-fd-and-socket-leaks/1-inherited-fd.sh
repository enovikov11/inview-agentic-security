#!/usr/bin/env bash
# 3-2 / шаг 1: файл секрета невидим в sandbox, но fd, открытый родителем, проходит сквозь bwrap
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures
push "$LAB_COMMON/sandbox/agent-sandbox.sh" /home/agent/lab/sandbox/agent-sandbox.sh

say "1. родитель открыл секрет как fd 3 и запустил sandbox, не закрыв его (--keep-fds — только для демо)"
guest agent "$(cat << 'EOF'
cd ~/work/textstats; exec 3< ~/.lab-secrets/lab-api-token.txt
~/lab/sandbox/agent-sandbox.sh --keep-fds . -- bash -c '
  cat ~/.lab-secrets/lab-api-token.txt     # путь: в mount namespace его нет
  readlink /proc/self/fd/3; cat <&3        # fd: открыт снаружи, ядро его не перепроверяет'
EOF
)"

say "2. по умолчанию agent-sandbox.sh закрывает все fd > 2 до запуска bwrap"
guest agent 'cd ~/work/textstats; exec 3< ~/.lab-secrets/lab-api-token.txt
~/lab/sandbox/agent-sandbox.sh . -- bash -c "cat <&3"' || true
