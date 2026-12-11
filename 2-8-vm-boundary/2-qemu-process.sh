#!/usr/bin/env bash
# 2-8 / шаг 2: VM — обычный процесс внешнего контейнера; что ему дали, видно в argv QEMU
# timeout: 90   (замер 0 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
show() { printf '%s$ %s%s\n' "$_C" "$*" "$_R"; }
need_vm
pid=$(cat "$LAB_VM_DIR/run/$LAB_VM_NAME/qemu.pid")
argv() { tr '\0' '\n' < "/proc/$pid/cmdline"; }
status() { grep -E '^(Uid|CapEff|Seccomp):' "$1" | tr -s '\t' ' ' | paste -sd' '; }

say "QEMU — обычный процесс контейнера (VMM в user space)"
run ps -o pid,user,rss,comm -p "$pid"
show "grep -E '^(Uid|CapEff|Seccomp):' /proc/$pid/status /proc/self/status"
echo "qemu:      $(status "/proc/$pid/status")"
echo "container: $(status /proc/self/status)"
note "у QEMU те же права, что у root контейнера, плюс fd на /dev/kvm:"
show "ls -l /proc/$pid/fd | grep -oE '/dev/kvm|kvm-vm|kvm-vcpu:N'"
ls -l "/proc/$pid/fd" | grep -oE '/dev/kvm|kvm-vm|kvm-vcpu:[0-9]+' | sort -uV | paste -sd' '

say "Что VM получила — argv QEMU"
show "tr '\\0' '\\n' < /proc/$pid/cmdline | grep -A1 -xE -- '-machine|-netdev|-drive|-fw_cfg'"
argv | grep -A1 -xE -- '-machine|-netdev|-drive|-fw_cfg' | grep -v -- '^--$' | paste -d' ' - - \
  | sed -E "s#/nix/store/[a-z0-9]{32}-[^/]*/bin/##g; s#$LAB_VM_DIR/##g; s#(cache|id|if|index|werror|format)=[^,]*,?##g; s#,\$##"
note "одна сеть: slirp restrict=on — только SSH на loopback контейнера и 10.0.2.100:8080 → relay"
printf 'общие каталоги и проброс устройств (9p, virtiofs, vfio, vhost-user) в argv: %s\n' \
  "$(argv | grep -ciE 'virtfs|fsdev|9p|virtiofs|vfio|vhost-user')"
