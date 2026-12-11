#!/usr/bin/env bash
# 1-2 / шаг 3: credentials Claude и control plane живут во внешнем контейнере — в госте их нет даже для root
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm

say "Контейнер: что QEMU передаёт гостю"
note "диски, сеть и fw_cfg из командной строки QEMU этого инстанса ($LAB_VM_NAME)"
qemu=$(tr '\0' ' ' < "/proc/$(cat "$LAB_VM_DIR/run/$LAB_VM_NAME/qemu.pid")/cmdline") || exit 1
grep -oE 'file=[^ ,]*(qcow2|img)' <<< "$qemu" | awk -F/ '{print "disk:   " $NF}'
grep -oE 'restrict=on|guestfwd=tcp:[0-9.:]+' <<< "$qemu" | awk '{print "net:    " $0}'
grep -oE 'name=opt/lab/[a-z_]+,file=[^ ]*' <<< "$qemu" | awk -F'[=,/]' '{print "fw_cfg: " $2 "/" $3 "/" $4 " <- " $NF}'
echo "общих каталогов (virtfs/9p/virtiofs): $(grep -cE -- '-virtfs|-fsdev|virtio-9p|virtiofs|vhost-user-fs' <<< "$qemu")"

say "Guest, root: ищем credentials Claude и репозиторий лабы"
guest root 'id -un; ls -d /root/.claude /root/.claude.json /work/repo 2>&1
find / \( -path /proc -o -path /sys \) -prune -o -name ".claude*" -print | wc -l' || exit 1

say "Guest: файловые системы — только свои диски"
guest root 'grep "^/dev/" /proc/mounts | cut -d" " -f1-3 | sort -u
grep -E " (9p|virtiofs|nfs4?) " /proc/mounts | wc -l' || exit 1
