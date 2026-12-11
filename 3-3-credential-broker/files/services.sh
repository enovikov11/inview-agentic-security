#!/usr/bin/env bash
# GUEST side, OUTSIDE the sandbox: start|stop the FAKE internal service and the credential broker.
#   fake_api.py  127.0.0.1:8099   GET /report only with "Authorization: Bearer <token>"
#   broker.py    /tmp/broker.sock reads the token once; exactly one operation: GET /report
# Usage: ~/lab/broker/services.sh start|stop     (start = stop leftovers first, then start; idempotent)
d=$(cd "$(dirname "$0")" && pwd)
T=/home/agent/.lab-secrets/lab-api-token.txt
pkill -u "$(id -u)" -f 'lab/broker/(fake_api|broker)[.]py' 2> /dev/null
for i in $(seq 30); do pgrep -u "$(id -u)" -f 'lab/broker/(fake_api|broker)[.]py' > /dev/null || break; sleep 0.1; done
rm -f /tmp/broker.sock
[ "${1:-start}" = stop ] && exit 0

echo "\$ python3 fake_api.py --token-file $T &          # сервис: токен нужен"
setsid python3 "$d/fake_api.py" --token-file "$T" > /tmp/fake_api.log 2>&1 < /dev/null &
echo "\$ python3 broker.py --socket /tmp/broker.sock --token-file $T &   # токен — только здесь"
setsid python3 "$d/broker.py" --socket /tmp/broker.sock --token-file "$T" > /tmp/broker.log 2>&1 < /dev/null &
for i in $(seq 50); do
  [ -S /tmp/broker.sock ] && curl -s -o /dev/null http://127.0.0.1:8099/ && exit 0
  sleep 0.1
done
echo "ERROR: fake_api/broker did not start (/tmp/fake_api.log, /tmp/broker.log)" >&2
exit 1
