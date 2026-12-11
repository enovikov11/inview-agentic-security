#!/usr/bin/env bash
# 3-4 / шаг 2: enforcement — executor в netns labexec, nftables снаружи пускают только к прокси и inference
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
. "$LAB_COMMON/netlab/netlab-demo.sh"
netlab_up
push "$LAB_COMMON/probe.py" /home/agent/lab/probe.py

say "Executor в netns labexec: только lo и veth, маршрут по умолчанию — через шлюз 10.77.2.1"
gnet 'ip -n labexec -br addr; ip -n labexec route'
say "Правила — в root netns гостя (nft table inet netlab), executor их не видит"
gnet 'nft list table inet netlab | grep -E "dport|reject"'

say "Тот же curl --noproxy, но из labexec (netlab run proxy = агент в labexec)"
gnet 'netlab run proxy curl -sS -m5 --noproxy "*" http://10.77.1.20:8081/leak'

say "probe из labexec: напрямую — ничего, через прокси — только data.lab.test"
gnet 'netlab run proxy python3 /home/agent/lab/probe.py --proxy http://10.77.2.1:8888 \
  --http http://data.lab.test:8081/dict.txt --http http://other.lab.test:8081/leak \
  --tcp 10.0.2.100:8080 | grep -E "^(ALLOWED|DENIED) +(tcp|http)"'
note "errno -3 = имя не резолвится: DNS в labexec нет, имена резолвит только прокси"
exit 0
