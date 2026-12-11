#!/usr/bin/env bash
# 2-8 / шаг 3: два экземпляра ядра — контейнер (= ядро хоста) и гость; одна сборка, поэтому сравниваем boot_id
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm
both() {   # одна и та же команда: слева внешний контейнер, справа root гостя
  printf '%s$ %s%s\n' "$_C" "$1" "$_R"
  printf '  %-10s %s\n' container "$(bash -c "$1" 2>&1)" guest "$("$LAB_SCRIPTS/vm-ssh.sh" root "$1" 2>&1 < /dev/null)"
}

say "Версия ядра: побайтно одинаковая — это одна и та же сборка NixOS"
both 'cut -d" " -f3,13- /proc/version'
note "uname ничего не доказывает: экземпляры ядра различаем по boot_id"

say "Разные экземпляры ядра"
both 'cat /proc/sys/kernel/random/boot_id'
both 'grep -o "nixos-system-[a-z]*" /proc/cmdline'
both 'echo "uptime $(cut -d. -f1 /proc/uptime) s"'
note "в контейнере это boot_id, cmdline и uptime ХОСТА: ядро общее"

say "Разное железо: у гостя виртуальные CPU и RAM"
both 'grep MemTotal /proc/meminfo'
both 'echo "CPU $(nproc), hypervisor-флаг у $(grep -c hypervisor /proc/cpuinfo)"'
