# 2-9. Агент внутри VM

> VM и есть песочница: root гостя всесилен внутри своего ядра, а наружу ведёт только то, что открыл QEMU.

- Root гостя монтирует, создаёт netns, грузит модули — в ядре гостя; root контейнера на mount и netns получает EPERM
- Сеть режется снаружи гостя (slirp `restrict=on`): даже root гостя достаёт только 10.0.2.100:8080 → relay
- Агент в VM видит всё, что в неё положили (FAKE-токен читается): VM защищает то, что снаружи неё
- podman в госте делит ядро гостя (тот же `boot_id`), стартует за доли секунды; VM — десятки секунд и ГиБ RAM

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-guest-root.sh`](1-guest-root.sh) | контейнер vs guest (root) | контейнер: `permission denied`; гость: `tmpfs`, `dummy`; `curl rc=7` |
| [`./2-probe-routes.sh`](2-probe-routes.sh) | guest (agent) | `ALLOWED` 10.0.2.100:8080 (`HTTP 200`); `DENIED` 10.0.2.2, 1.1.1.1, DNS |
| [`./3-pi-in-vm.sh`](3-pi-in-vm.sh) | guest (agent) | `wrap: (none)`, tool calls в госте, `RESULT=PASS` |
| [`./4-container-vs-vm.sh`](4-container-vs-vm.sh) | guest → sandbox (podman) | `совпадает: одно ядро`; старт ~0.4 с vs ~11 с + упаковка образа; RSS QEMU ~3 GiB |

**Вывод:** гарантирует, что даже root агента в госте упирается в границу VM (KVM/QEMU) и в сеть, заданную снаружи;
не гарантирует изоляцию внутри VM: секреты гостя видны агенту, а единственный выход сужает уже relay (allowlist API).
