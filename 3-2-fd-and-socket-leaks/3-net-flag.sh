#!/usr/bin/env bash
# 3-2 / шаг 3: --net (нужен агенту для inference) отдаёт sandbox всю сеть guest: локальный TCP и abstract sockets
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures
push "$LAB_COMMON/sandbox/agent-sandbox.sh" /home/agent/lab/sandbox/agent-sandbox.sh
quiet agent 'pkill -u agent -f "LISTEN:(lab-admin|8098)"; true'

say "1. вне sandbox: abstract socket @lab-admin (в файловой системе его нет) и TCP 127.0.0.1:8098"
guest agent "$(cat << 'EOF'
socat ABSTRACT-LISTEN:lab-admin,fork EXEC:'echo reached abstract @lab-admin' > /dev/null 2>&1 & A=$!
socat TCP-LISTEN:8098,bind=127.0.0.1,reuseaddr,fork EXEC:'echo reached tcp 127.0.0.1 8098' > /dev/null 2>&1 & L=$!
sleep 0.5; cd ~/work/textstats
for net in "" --net; do
  echo "--- agent-sandbox.sh $net"
  ~/lab/sandbox/agent-sandbox.sh $net . -- bash -c '
    socat -t1 - ABSTRACT-CONNECT:lab-admin; socat -t1 - TCP:127.0.0.1:8098' < /dev/null 2>&1 \
    | grep -oE 'reached.*|E .*refused'
done
kill $A $L
EOF
)"
