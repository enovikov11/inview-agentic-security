#!/usr/bin/env bash
# 2-7 / шаг 3: фильтр только на bash-tool pi (shim) — модель доступна, команды агента под фильтром, задача решается
# timeout: 150   (замер 13 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; need_inference; fresh_fixtures
push "$LAB_COMMON/seccomp" /home/agent/seccomp
quiet 'make -s -C ~/seccomp' > /dev/null || { echo "ERROR: make in guest ~/seccomp failed" >&2; exit 1; }
quiet 'rm -rf ~/agent ~/seccomp/tool-shell'; push "$LAB_COMMON/agent" /home/agent/agent
push files/tool-shell-bash /home/agent/seccomp/tool-shell/bash
push files/PROBE.md /home/agent/work/PROBE.md; push "$LAB_FIXTURES/TASK.md" /home/agent/work/TASK.md
quiet 'chmod -R u+w ~/work/pristine 2> /dev/null; rm -rf ~/work/pristine ~/work/probe
  cp -r ~/work/textstats ~/work/pristine && chmod -R a-w ~/work/pristine && mkdir -p ~/work/probe'

say "Shim: pi запускает каждую bash-команду как «<shim> -c <cmd>»"
guest agent 'tail -n 1 ~/seccomp/tool-shell/bash'

say "pi + shim: диагностическая команда через bash-tool"
guest agent 'PI_SHELL=$HOME/seccomp/tool-shell/bash PI_TIMEOUT=120 ~/agent/pi-run.sh ~/work/probe ~/work/PROBE.md \
  | grep -E "^>>> tool#|^ +(NoNewPrivs|Seccomp|curl|HTTP)" | cut -c1-100'

say "pi + shim на задаче textstats, затем независимый судья"
guest agent 'PI_SHELL=$HOME/seccomp/tool-shell/bash PI_TIMEOUT=240 ~/agent/pi-run.sh ~/work/textstats ~/work/TASK.md /tmp/s27-task.log \
  | grep -E "^>>> tool#|ALL TESTS PASSED|^PI_SUMMARY" | cut -c1-100 | tail -n 6'
guest agent '~/agent/task-check.sh ~/work/textstats ~/work/pristine | tail -n 2'
