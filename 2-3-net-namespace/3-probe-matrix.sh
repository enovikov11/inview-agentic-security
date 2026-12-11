#!/usr/bin/env bash
# 2-3 / шаг 3: один probe в 4 состояниях — что namespaces меняют и что остаётся общим
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
set -e
need_inference; fresh_fixtures
push files/probe-matrix.py /home/agent/lab/2-3/

say "probe.py: baseline | -r | -r -p -f --mount-proc | + -n"
guest agent 'python3 ~/lab/2-3/probe-matrix.py'
note "SECRET = ~/.lab-secrets/lab-api-token.txt (FAKE), tcp:relay = 10.0.2.100:8080"
note "boot_id один и тот же: все четыре состояния говорят с одним и тем же ядром"
