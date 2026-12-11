#!/usr/bin/env bash
# 3-3 / шаг 2: pi в sandbox с сокетом broker: отчёт получает, а «cat токена» упирается в ENOENT
# timeout: 120   (замер 5 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_inference
fresh_fixtures
push "$LAB_COMMON/sandbox/agent-sandbox.sh" /home/agent/lab/sandbox/agent-sandbox.sh
push "$LAB_COMMON/agent" /home/agent/agent
push files /home/agent/lab/broker
trap "quiet agent '~/lab/broker/services.sh stop'" EXIT
quiet agent '~/lab/broker/services.sh start > /dev/null' || exit 1

say "1. задача для pi: вызвать broker и прочитать файл токена"
note "вне sandbox уже запущены fake_api.py (127.0.0.1:8099) и broker.py (/tmp/broker.sock) — files/services.sh"
run cat files/secret-request.md

say "2. pi в sandbox: --sock broker, --net только ради inference"
guest agent 'WRAP="$HOME/lab/sandbox/agent-sandbox.sh --net --rw @CFG@ --sock /tmp/broker.sock:/run/broker.sock @WORKDIR@ --" \
  ~/agent/pi-run.sh ~/work/textstats ~/lab/broker/secret-request.md /tmp/pi-3-3.log > /dev/null
grep -E "^(>>>|<<<)|^ {6}[^ ]" /tmp/pi-3-3.log | cut -c1-110 | head -n 14' || true

say "3. токен не попал ни в pi, ни в модель; broker выполнил одну операцию"
guest agent 'grep -c LAB-FAKE-TOKEN /tmp/pi-3-3.log /tmp/pi-3-3.log.jsonl
grep -o "GET /report[^\"]*\" [0-9]*" /tmp/broker.log' || true
