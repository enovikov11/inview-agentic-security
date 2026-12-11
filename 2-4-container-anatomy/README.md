# 2-4. Анатомия контейнера: rootless Podman

> Контейнер = namespaces + cgroups + rootfs из образа + конфигурация, собранные runtime-ом (`podman` → `crun`).

- Rootless: «root» контейнера = `agent` гостя; uid 1..65536 → 100000+ через `newuidmap` (file caps, не setuid).
- Свои mnt/pid/net/uts/ipc/cgroup ns и userns (один на все контейнеры `agent`); ядро и time ns — общие с гостем.
- cgroup v2 делегирован пользователю systemd-ом: лимиты memory/pids реально применяются.
- По умолчанию 11 capabilities, seccomp-фильтр и сеть гостя (pasta); `--cap-drop=all`, `--network=none` — только явно.

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-image-and-uidmap.sh`](1-image-and-uidmap.sh) | guest → sandbox (podman) | `0 1000 1` + `1 100000 65536`; внутри `uid=0(root)`, `/home/agent`: No such file |
| [`./2-namespaces-cgroups.sh`](2-namespaces-cgroups.sh) | guest → sandbox (podman) | `agent sleep`; `time=общий`, остальные `свой`; `67108864 32`; `exit=137` |
| [`./3-caps-and-network.sh`](3-caps-and-network.sh) | guest → sandbox (podman) | `CapEff: …800405fb` → `0`, `Seccomp: 2`; pasta: relay `ALLOWED`; `none`: `ENETUNREACH` |

Тестер полномочий внутри контейнера: [probe.py](../_meta/common/probe.py).

**Вывод:** гарантирует свой rootfs, лимиты и отсутствие host-root (побег без эксплойта ядра даёт только права `agent`);
не гарантирует защиту от уязвимостей общего ядра и безопасность «по умолчанию».
