#!/usr/bin/env bash
# 2-6 / шаг 3: no_new_privs — без него непривилегированный процесс не может поставить фильтр; с ним setuid не работает
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm
push "$LAB_COMMON/seccomp" /home/agent/seccomp
quiet 'make -s -C ~/seccomp' > /dev/null || { echo "ERROR: make in guest ~/seccomp failed" >&2; exit 1; }

say "Без no_new_privs и без CAP_SYS_ADMIN ядро отказывает в фильтре"
guest agent 'grep NoNewPrivs /proc/self/status; ~/seccomp/seccomp-run --no-nnp-demo --deny-inet -- true; echo "rc=$?"'

say "Обычно setuid-sudo становится root (и просит пароль)"
guest agent 'ls -l /run/wrappers/bin/sudo; sudo -n true; echo "rc=$?"'

say "Под no_new_privs (seccomp-run ставит его перед фильтром) execve не повышает привилегии"
guest agent '~/seccomp/seccomp-run -q --deny-inet -- sudo -n true; echo "rc=$?"'
