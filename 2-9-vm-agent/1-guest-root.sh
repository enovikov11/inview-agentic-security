#!/usr/bin/env bash
# 2-9 / шаг 1: root гостя может то, чего не может root контейнера, — но только внутри своего ядра
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm
mnt=$(mktemp -d /tmp/lab-2-9.XXXXXX); trap 'rmdir "$mnt" 2> /dev/null' EXIT

say "Root внешнего контейнера (rootless podman, без CAP_SYS_ADMIN): ядро хоста отказывает"
run mount -t tmpfs none "$mnt" 2>&1 | grep -v dmesg
run unshare -n true 2>&1

say "Root гостя — настоящий root ядра гостя"
guest root 'mkdir -p /mnt/t && mount -t tmpfs none /mnt/t && findmnt -n -o TARGET,FSTYPE /mnt/t && umount /mnt/t
ip netns add demo && ip netns list && ip netns del demo
modprobe dummy && lsmod | grep ^dummy && rmmod dummy'

say "…но сеть режет QEMU снаружи гостя: root гостя её не переконфигурирует"
guest root 'curl -sS -m 3 http://10.0.2.2:18080/v1/models; echo "curl rc=$?"'
true
