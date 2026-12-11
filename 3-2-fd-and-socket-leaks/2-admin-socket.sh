#!/usr/bin/env bash
# 3-2 / шаг 2: Unix socket «админки» (как docker.sock), примонтированный в sandbox = команды вне sandbox
# timeout: 120   (замер 4 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures
push "$LAB_COMMON/sandbox/agent-sandbox.sh" /home/agent/lab/sandbox/agent-sandbox.sh
quiet agent 'pkill -u agent -f "UNIX-LISTEN:/tmp/admin[.]sock"; rm -f /tmp/admin.sock; true'

say "1. вне sandbox слушает «админка»: исполняет всё, что пришло в сокет; в sandbox — один --sock"
guest agent "$(cat << 'EOF'
socat UNIX-LISTEN:/tmp/admin.sock,fork,mode=600 EXEC:bash,stderr > /dev/null 2>&1 & ADMIN=$!; sleep 0.5
cd ~/work/textstats; T=/home/agent/.lab-secrets/lab-api-token.txt
~/lab/sandbox/agent-sandbox.sh --sock /tmp/admin.sock:/run/admin.sock . -- bash -c "
  hostname; cat $T                                                      # сам sandbox
  echo 'hostname; cat $T' | socat -t2 - UNIX-CONNECT:/run/admin.sock    # через сокет"
kill $ADMIN
EOF
)"

say "2. без --sock путь к сокету в sandbox не существует"
guest agent "$(cat << 'EOF'
socat UNIX-LISTEN:/tmp/admin.sock,fork,mode=600 EXEC:bash,stderr > /dev/null 2>&1 & ADMIN=$!; sleep 0.5
~/lab/sandbox/agent-sandbox.sh ~/work/textstats -- socat -t2 - UNIX-CONNECT:/tmp/admin.sock < /dev/null 2>&1 | grep -o 'connect.*'
kill $ADMIN
EOF
)"
quiet agent 'rm -f /tmp/admin.sock'
