#!/usr/bin/env bash
# 2-9 / шаг 4: контейнер (rootless podman внутри гостя) vs VM — ядро, время старта, память
# timeout: 150   (замер 12 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures
run_dir=$LAB_VM_DIR/run/$LAB_VM_NAME

say "Контейнер (rootless podman в госте) vs сама VM"
printf '%s$ %s%s\n' "$_C" "[guest agent] bash -s < files/compare-guest.sh   # boot_id, MemTotal, podman run, memory.peak" "$_R"
out=$("$LAB_SCRIPTS/vm-ssh.sh" agent 'bash -s' < files/compare-guest.sh) || { echo "$out"; exit 1; }
v() { grep -m1 "^$1 " <<< "$out" | cut -d' ' -f2-; }
boot=$(tail -n 1 "$run_dir/boot-times.log")          # vm-start.sh пишет строку при каждой загрузке
rss=$(grep VmRSS "/proc/$(cat "$run_dir/qemu.pid")/status" | tr -s ' ' | cut -d' ' -f2)
same="РАЗНЫЕ ядра"; [ "$(v GUEST_BOOT_ID)" = "$(v PODMAN_BOOT_ID)" ] && same="совпадает: одно ядро"

{ printf '%s\t%s\t%s\n' "" "podman в госте" "VM" \
    "ядро" "boot_id $(v PODMAN_BOOT_ID | cut -c1-13)…" "boot_id $(v GUEST_BOOT_ID | cut -c1-13)… ($same)" \
    "RAM" "MemTotal $(v PODMAN_MEMTOTAL_KB) kB" "MemTotal $(v GUEST_MEMTOTAL_KB) kB" \
    "старт" "podman run true: $(grep '^PODMAN_RUN_TRUE_MS' <<< "$out" | cut -d' ' -f2 | paste -sd/) мс" \
            "до SSH $(grep -oE 'boot_to_ssh=[0-9.]+s' <<< "$boot" | cut -d= -f2) + образ /nix/store $(grep -oE 'prep=[0-9.]+s' <<< "$boot" | cut -d= -f2)" \
    "память" "make+cc: memory.peak $(( $(v PODMAN_BUILD_PEAK_KB) / 1024 )) MiB" \
             "used в госте $(v GUEST_MEM_USED_MIB) MiB; RSS QEMU $(( rss / 1024 )) MiB"
} | LC_ALL=C.UTF-8 column -t -s $'\t'
note "контейнер видит MemTotal гостя: память ему не виртуализируют, только ограничивают cgroup"
note "RSS QEMU растёт с нагрузкой гостя (page cache) и без balloon хосту не возвращается"
