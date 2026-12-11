#!/usr/bin/env bash
# 2-3 / шаг 2: IPC ns; namespaces как объекты ядра — lsns показывает, nsenter входит
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
set -e
need_vm
quiet agent 'ipcrm --all=msg'

say "IPC ns: SysV-очередь гостя внутри не видна"
guest agent 'ipcmk -Q; ipcs -q | grep -E "^(key|0x)"; echo "-- внутри unshare -r --ipc:"; unshare -r --ipc ipcs -q | grep -E "^(key|0x)"; ipcrm --all=msg'

say "Процесс со своими user+net+uts ns: lsns показывает все 8 его namespaces"
guest agent 'unshare -r --net --uts sh -c "hostname box; exec sleep 30" &
sleep 0.5; echo "sleep: PID $!"; lsns -p $! -o TYPE,NS,PID
nsenter -t $! -U -n -u --preserve-credentials sh -c "hostname; ip -br link"
kill $!'
note "строки с PID sleep — его собственные ns; остальные общие с гостем"
note "nsenter = setns(2): войти в чужие namespaces, если хватает прав (здесь: свой userns)"
