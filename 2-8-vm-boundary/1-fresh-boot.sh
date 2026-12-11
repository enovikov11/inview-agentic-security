#!/usr/bin/env bash
# 2-8 / шаг 1: свежий гость — удалить writable-диск VM (root.qcow2) и загрузить её заново (30-70 с)
# timeout: 300   (замер 32 с; свежая VM грузится до 300 с под нагрузкой; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
show() { printf '%s$ %s%s\n' "$_C" "$*" "$_R"; }
export BOOT_TIMEOUT=${BOOT_TIMEOUT:-300}   # упаковка образа под нагрузкой диска бывает дольше обычных 15-20 с

say "Свежий гость: стоп VM и удаление её writable-диска root.qcow2"
show ../_meta/scripts/vm-reset.sh
../_meta/scripts/vm-reset.sh | sed -E "s#$LAB_REPO/##g" || exit 1

say "Загрузка: упаковка /nix/store в erofs-образ, QEMU/KVM, ожидание SSH"
note "ядро и /nix/store берутся из контейнера, образ пакуется заново; всё, что натворил прошлый агент, ушло вместе с overlay"
show ../_meta/scripts/vm-start.sh
out=$(../_meta/scripts/vm-start.sh) || { echo "$out"; exit 1; }
grep -E "is up|fresh disk|store image|QEMU start|total" <<< "$out"

say "Внутри — чистая система без следов прошлых прогонов"
guest agent 'uptime -p; ls ~/runs ~/.lab-secrets'
fresh_fixtures
note "fixtures (textstats + FAKE-секреты) снова положены в гостя"
