#!/usr/bin/env bash
# 2-4 / шаг 2: namespaces, cgroup-лимиты и mounts контейнера — со стороны гостя и изнутри
# timeout: 120   (замер 3 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm
quiet agent 'podman image exists labbox || podman load -q -i /etc/lab/images/labbox.tar >/dev/null
podman rm -f -t0 box >/dev/null 2>&1; true'

say "Контейнер с лимитами — снаружи обычный процесс пользователя agent"
guest agent 'podman run -d --name box --memory 64m --pids-limit 32 labbox sleep 600 >/dev/null
pid=$(podman inspect -f "{{.State.Pid}}" box); ps -o pid,user,comm -p $pid' || exit 1

say "Namespaces процесса: свои у контейнера, общий с гостем — только time"
guest agent 'pid=$(podman inspect -f "{{.State.Pid}}" box)
for n in user mnt pid net uts ipc cgroup time; do
  [ "$(readlink /proc/$$/ns/$n)" = "$(readlink /proc/$pid/ns/$n)" ] && echo "$n=общий" || echo "$n=свой"
done | paste -sd" "'

say "cgroup v2: лимиты в scope контейнера (снаружи) и внутри"
guest agent 'pid=$(podman inspect -f "{{.State.Pid}}" box); cg=$(cut -d: -f3 /proc/$pid/cgroup)
echo "$cg" | sed -E "s/(libpod-.{12})[0-9a-f]+/\1…/"; cat /sys/fs/cgroup$cg/{memory,pids}.max | paste -sd" "
podman exec box cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/pids.max | paste -sd" "'

say "Mounts внутри: / = overlay образа, /sys и /proc/sys только для чтения"
guest agent 'podman exec box grep -E " (/|/sys|/proc/sys) " /proc/mounts | cut -d, -f1'
quiet agent 'podman rm -f -t0 box >/dev/null'

say "Лимит работает: 200 MiB при --memory 64m → OOM-kill"
guest agent 'podman run --rm --memory 64m --memory-swap 64m labbox python3 -c "bytearray(200<<20)"; echo exit=$?'
