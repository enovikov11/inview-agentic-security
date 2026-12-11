#!/usr/bin/env bash
# 3-5 / шаг 1: что allowlist-прокси проверяет: DNS только у прокси, нет CONNECT, каждый hop, имя а не IP
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
. "$LAB_COMMON/netlab/netlab-demo.sh"
netlab_up            # агент в netns labexec; наружу — только прокси 10.77.2.1:8888 (allowlist: ^data\.lab\.test$)

say "DNS: в labexec нет резолвера, UDP/53 закрыт — имена резолвит только прокси"
gnet 'netlab run proxy getent ahostsv4 data.lab.test || echo "getent: не резолвится"
netlab run proxy dig +time=1 +tries=1 +short @10.0.2.3 data.lab.test | head -n 1'
say "CONNECT-туннель выключен (ConnectPort 0)"
gnet 'netlab run proxy curl -sS -p -x 10.77.2.1:8888 http://data.lab.test:8081/dict.txt'
say "Redirect data → other: второй hop — новый запрос, прокси проверяет и его"
gnet 'netlab run proxy curl -sSL -x 10.77.2.1:8888 -o /dev/null -w "%{http_code} hops=%{num_redirects}\n" \
  "http://data.lab.test:8081/go?to=http://other.lab.test:8081/via-redirect"'
say "Фильтр — по имени в URL: даже IP разрешённого хоста → 403"
gnet 'netlab run proxy curl -sS -x 10.77.2.1:8888 -o /dev/null -w "%{http_code}\n" http://10.77.1.10:8081/dict.txt'
say "Лог прокси: все отказы записаны"
gnet 'grep -oE "(Proxying refused|Refused CONNECT).*" /run/netlab/tinyproxy.log'
exit 0
