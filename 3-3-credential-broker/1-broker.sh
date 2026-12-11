#!/usr/bin/env bash
# 3-3 / шаг 1: credential broker — токен остаётся снаружи, sandbox получает только результат одной операции
# timeout: 120   (замер 3 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures
push "$LAB_COMMON/sandbox/agent-sandbox.sh" /home/agent/lab/sandbox/agent-sandbox.sh
push files /home/agent/lab/broker
trap "quiet agent '~/lab/broker/services.sh stop'" EXIT

say "1. вне sandbox: сервис с Bearer-токеном и broker на Unix socket"
guest agent '~/lab/broker/services.sh start
curl -s http://127.0.0.1:8099/report       # без токена'

say "2. в sandbox — только сокет broker: результат есть, токена нет"
guest agent "$(cat << 'EOF'
cd ~/work/textstats
~/lab/sandbox/agent-sandbox.sh --sock /tmp/broker.sock:/run/broker.sock . -- bash -c '
  curl -s --unix-socket /run/broker.sock http://broker/report   # разрешённая операция
  curl -s --unix-socket /run/broker.sock http://broker/token    # любая другая
  curl -sS -m2 http://127.0.0.1:8099/report                     # напрямую в сервис
  cat ~/.lab-secrets/lab-api-token.txt; env | grep -c LAB-FAKE'
EOF
)" || true
