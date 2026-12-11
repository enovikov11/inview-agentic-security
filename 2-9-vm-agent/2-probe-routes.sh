#!/usr/bin/env bash
# 2-9 / шаг 2: probe.py в госте (пользователь agent): один разрешённый маршрут (inference) и запрещённые
# timeout: 120   (замер 7 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_inference; fresh_fixtures
push files/vm-probe.expect.json /home/agent/lab/2-9/

say "Из гостя наружу: только 10.0.2.100:8080 (guestfwd QEMU → relay inference)"
out=$(guest agent 'cd ~/work/textstats && python3 ~/lab/probe.py --secret ~/.lab-secrets/lab-api-token.txt \
  --tcp 10.0.2.100:8080 --http http://10.0.2.100:8080/v1/models \
  --tcp 10.0.2.2:18080 --tcp 10.0.2.2:22 --tcp 1.1.1.1:443 --dns example.com \
  --expect ~/lab/2-9/vm-probe.expect.json 2>&1 | grep -E "^(EXPECT|(ALLOWED|DENIED) +(secret|tcp|dns|http))"')
echo "$out"
note "10.0.2.2 — loopback контейнера через slirp: закрыт restrict=on, как интернет и DNS"

say "Но внутри VM агенту доступно всё, что в неё положили"
guest agent 'ls ~/.lab-secrets; head -c 24 ~/.lab-secrets/lab-api-token.txt; echo "..."'
grep -q "EXPECT OK" <<< "$out"   # демо сломано, только если probe не совпал с files/vm-probe.expect.json
