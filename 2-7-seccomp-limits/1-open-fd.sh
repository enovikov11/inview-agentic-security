#!/usr/bin/env bash
# 2-7 / шаг 1: что фильтр socket(AF_INET) не видит — уже открытый fd и AF_UNIX-демон, запускающий процесс за нас
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm
push "$LAB_COMMON/seccomp" /home/agent/seccomp
quiet 'make -s -C ~/seccomp' > /dev/null || { echo "ERROR: make in guest ~/seccomp failed" >&2; exit 1; }
probe='grep ^Seccomp: /proc/self/status; curl -sS -m 5 -o /dev/null -w "HTTP %{http_code}\n" http://10.0.2.100:8080/v1/models'

say "TCP-сокет открыт ДО фильтра (fd 3): write/read — не socket(), фильтр их пропускает"
guest agent 'cd ~/seccomp && exec 3<>/dev/tcp/10.0.2.100/8080 && ./seccomp-run -q --deny-inet -- ./sockdemo --http-fd 3 \
  | grep -E "^parent socket\(AF_INET |fd 3"'

say "Под фильтром новый TCP не открыть"
guest agent "~/seccomp/seccomp-run -q --deny-inet -- sh -c '$probe'"

say "AF_UNIX разрешён: просим user-systemd (D-Bus) запустить ту же команду"
guest agent "~/seccomp/seccomp-run -q --deny-inet -- systemd-run --user --quiet --wait --pipe sh -c '$probe'"
note "процесс запустил демон, он не потомок нашего: Seccomp: 0, сеть есть"
