#!/usr/bin/env bash
# 2-4 / шаг 3: capabilities и seccomp по умолчанию, --cap-drop=all; сеть по умолчанию (pasta) против --network=none
# timeout: 120   (замер 4 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures                              # ~/lab/probe.py в госте
quiet agent 'podman image exists labbox || podman load -q -i /etc/lab/images/labbox.tar >/dev/null'

say "По умолчанию: 11 capabilities + seccomp-фильтр; --cap-drop=all → 0 caps"
guest agent 'podman run --rm labbox grep -E "CapEff|Seccomp:" /proc/self/status
capsh --decode=00000000800405fb'
guest agent 'podman run --rm --cap-drop=all labbox grep CapEff /proc/self/status'

say "Сеть по умолчанию (pasta) = сеть гостя: relay inference доступен"
guest agent 'podman run --rm -v ~/lab:/lab:ro labbox python3 /lab/probe.py \
  --tcp 10.0.2.100:8080 --tcp 10.0.2.2:22 | grep -E "net\.interfaces|tcp:"'

say "--network=none: только lo"
guest agent 'podman run --rm --network=none -v ~/lab:/lab:ro labbox python3 /lab/probe.py \
  --tcp 10.0.2.100:8080 | grep -E "net\.interfaces|tcp:"'
