#!/usr/bin/env bash
# 2-8 / шаг 4: виртуальное железо гостя — что QEMU эмулирует и чего в госте нет (общих каталогов, GPU, /work)
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm

say "Гость знает, что он в KVM"
guest root 'systemd-detect-virt; dmesg | grep -m1 "Hypervisor detected"'

say "Устройства PCI — их эмулирует QEMU"
guest root 'lspci | sed -E "s/^[^ ]+ //; s/(Intel Corporation|Red Hat, Inc.) //; s/ \(.*//" | sort | uniq -c'
note "virtio: сеть, 2 диска, rng, ввод; VGA/USB/SATA — лишние дефолты q35"

say "Чего нет: общих каталогов, GPU, файлов контейнера"
guest root 'echo "9p/virtiofs mounts: $(grep -cE " (9p|virtiofs) " /proc/mounts)"
echo "GPU: $(lspci | grep -ciE "nvidia|3d controller")"
ls /work
echo "fw_cfg opt/lab: $(ls /sys/firmware/qemu_fw_cfg/by_name/opt/lab/)"'
true
