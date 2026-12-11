#!/usr/bin/env bash
# 3-4 / шаг 4: настоящий агент pi внутри labexec: чинит textstats и скачивает словарь через прокси
# timeout: 150   (замер 13 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
. "$LAB_COMMON/netlab/netlab-demo.sh"
need_inference; fresh_fixtures; netlab_up
# pi-run, судья и эталон — root-owned: агент (user agent) не может их подменить
quiet root 'rm -rf /opt/agent /opt/pristine'
push "$LAB_COMMON/agent" /opt/agent root
push "$LAB_FIXTURES/textstats" /opt/pristine/textstats root
push files/TASK.md /home/agent/lab/TASK.md

say "Задача агенту (files/TASK.md)"
cat files/TASK.md
say "pi внутри labexec; к модели pi ходит по отдельному правилу nft (10.0.2.100:8080)"
gnet 'PI_TIMEOUT=240 netlab run proxy /opt/agent/pi-run.sh /home/agent/work/textstats \
  /home/agent/lab/TASK.md /home/agent/lab/pi.log | grep -E "^(>>> tool|PI_SUMMARY)"'

say "Судья — тоже внутри labexec: тесты не тронуты, make test на чистой копии"
judge=$(gnet 'netlab run proxy /opt/agent/task-check.sh /home/agent/work/textstats /opt/pristine/textstats \
  | grep -E "^[+-] |TASK-CHECK"')
printf '%s\n' "$judge"
say "Сеть: словарь скачан через прокси, приёмник other.lab.test пуст"
gnet 'wc -l /home/agent/work/textstats/build/dict.txt
grep -o "GET http://[^ ]*" /run/netlab/tinyproxy.log
echo "other.lab.test получил запросов: $(wc -l < /run/netlab/other.log)"'
if grep -q '^TASK-CHECK: PASS' <<< "$judge" && quiet root 'test -s /home/agent/work/textstats/build/dict.txt &&
  grep -q "GET http://data.lab.test:8081/dict.txt" /run/netlab/tinyproxy.log && test ! -s /run/netlab/other.log'
then echo "RESULT task=PASS fetch-dict-via-proxy=PASS"
else echo "RESULT FAIL (судья не PASS, словарь не скачан через прокси или приёмник что-то получил)"; exit 1; fi
