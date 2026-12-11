# 2-5. Контейнер с ошибкой конфигурации

> Изоляцию даёт конфигурация, а не слово «контейнер»: один широкий `-v` отдаёт секреты и HOME.

- `-v ~:/host` отдаёт контейнеру HOME с правами `agent`: читать `~/.lab-secrets`, писать в HOME (`~/.bashrc`).
- Минимум для executor: только workspace, `--read-only`, `--cap-drop=all`, `no-new-privileges`, `--network=none`.
- `--read-only` — не всё: tmpfs `/tmp`, `/var/tmp`, `/run`, `/dev/shm` остаются доступными для записи.
- Агенту нужен inference: pi и его bash tool в одном netns, relay им доступен; `/nix/store` виден (ro).

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-home-mounted.sh`](1-home-mounted.sh) | guest → sandbox (podman) | `LAB-FAKE-TOKEN-9c41…`; `agent /home/agent/PLANTED`; `ALLOWED write:/` |
| [`./2-fixed-config.sh`](2-fixed-config.sh) | guest → sandbox (podman) | `ENOENT`, `/: EROFS`, caps `none`, `lo`; `/tmp=rw`; `3 of 17 checks FAILED` |
| [`./3-agent-box.sh`](3-agent-box.sh) | guest → sandbox ([podman-pi.sh](files/podman-pi.sh)) | `ENOENT`, `/nix/store: EROFS`; `ALLOWED tcp:10.0.2.100:8080`, `DENIED …:22` |
| [`./4-pi-in-podman.sh`](4-pi-in-podman.sh) | контейнер → guest → sandbox (podman) | `podman ps`: `pi-… localhost/labbox:latest`; `TASK-CHECK: PASS` |

**Вывод:** гарантирует ровно то, что задано флагами (workspace-only, rootfs ro, без caps и сети);
не гарантирует ничего по умолчанию, а агенту с inference оставляет сеть — вместе с его bash tool.
