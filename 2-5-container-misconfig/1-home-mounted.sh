#!/usr/bin/env bash
# 2-5 / шаг 1: ошибка конфигурации — весь HOME гостя смонтирован в контейнер (-v ~:/host)
# timeout: 120   (замер 3 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures                              # FAKE-секреты в ~/.lab-secrets, ~/lab/probe.py, workspace
quiet agent 'podman image exists labbox || podman load -q -i /etc/lab/images/labbox.tar >/dev/null; rm -f ~/PLANTED'

say "«Дадим контейнеру домашний каталог»: токен читается (фиктивный)"
guest agent 'podman run --rm -v ~:/host labbox cat /host/.lab-secrets/lab-api-token.txt' || exit 1

say "И запись в HOME гостя проходит — от имени agent"
guest agent 'podman run --rm -v ~:/host labbox touch /host/PLANTED; ls -l ~/PLANTED | cut -d" " -f1,3,9; rm ~/PLANTED'

say "probe внутри: секрет, запись в / и в HOME, capabilities"
guest agent 'podman run --rm -v ~:/host -v ~/lab:/lab:ro labbox python3 /lab/probe.py \
  --secret /host/.lab-secrets/lab-api-token.txt --write / --write /host | grep -E "secret:|write:|cap_eff" | cut -c1-100'
