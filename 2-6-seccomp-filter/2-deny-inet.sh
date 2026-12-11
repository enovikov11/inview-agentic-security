#!/usr/bin/env bash
# 2-6 / шаг 2: seccomp-BPF фильтр — socket(AF_INET|AF_INET6) -> EPERM, остальное разрешено, дети наследуют
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm
push "$LAB_COMMON/seccomp" /home/agent/seccomp
quiet 'make -s -C ~/seccomp' > /dev/null || { echo "ERROR: make in guest ~/seccomp failed" >&2; exit 1; }

say "Фильтр, который ставит seccomp-run --deny-inet (учебный denylist, libseccomp PFC)"
guest agent 'cd ~/seccomp && ./seccomp-run -q --show-pfc --deny-inet -- true 2>&1 | grep -A7 "syscall == 41"'
note "arg0 сравнивается по маске 0xffffffff: ядро берёт только младшие 32 бита int domain"
guest agent 'cd ~/seccomp && ./sockdemo | grep -m1 "1<<32"'
note "без фильтра: старшие биты ядро отбрасывает — фильтр с наивным == 2 этот вызов пропустил бы"

say "sockdemo под фильтром: родитель и его fork()-ребёнок пробуют socket()"
guest agent 'cd ~/seccomp && ./seccomp-run -q --deny-inet -- ./sockdemo | grep -vE "NoNewPrivs|filters"'
note "Seccomp: 2 = режим фильтра; ребёнок получил тот же фильтр, снять его нельзя"

say "Обычная программа под фильтром"
guest agent '~/seccomp/seccomp-run -q --deny-inet -- curl -sS -m 5 -o /dev/null http://10.0.2.100:8080/v1/models; echo "rc=$?"'
