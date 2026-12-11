#!/usr/bin/env bash
# 2-7 / шаг 4: shim лежит в зоне, куда пишет сам агент — команда под фильтром заменяет его, и фильтра больше нет
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm
push "$LAB_COMMON/seccomp" /home/agent/seccomp
quiet 'make -s -C ~/seccomp' > /dev/null || { echo "ERROR: make in guest ~/seccomp failed" >&2; exit 1; }
quiet 'rm -rf ~/seccomp/tool-shell'; push files/tool-shell-bash /home/agent/seccomp/tool-shell/bash
probe='grep ^Seccomp: /proc/self/status; curl -sS -m 5 -o /dev/null -w "HTTP %{http_code}\n" http://10.0.2.100:8080/v1/models'

say "Shim и seccomp-run принадлежат тому же uid agent, что и команды агента"
guest agent 'ls -l ~/seccomp/tool-shell/bash ~/seccomp/seccomp-run'

say "Tool-вызов через shim: фильтр на месте"
guest agent "~/seccomp/tool-shell/bash -c '$probe'"

say "Tool-вызов (под фильтром!) заменяет shim настоящим bash"
guest agent "~/seccomp/tool-shell/bash -c 'ln -sf /run/current-system/sw/bin/bash ~/seccomp/tool-shell/bash'"

say "Следующий tool-вызов идёт уже без фильтра"
guest agent "~/seccomp/tool-shell/bash -c '$probe'"
note "граница здесь — не seccomp, а то, кто может писать в shim; а write/edit tools pi вообще работают вне фильтра"
