# 2-1. User и PID namespaces

> Namespace меняет то, что процесс видит; «root» в user namespace — хозяин только своих объектов.

- `unshare -r`: обычный `agent` становится uid 0 со всеми 41 capability — но внутри своего user namespace.
- Объекты чужого userns (файлы настоящего root, hostname гостя, модули ядра) → `EACCES` / `EPERM`.
- PID namespace: процесс — PID 1, но `ps` читает старый `/proc` и видит все процессы гостя.
- Свой `/proc` требует ещё и mount namespace: `--mount-proc`.

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-user-namespace.sh`](1-user-namespace.sh) | guest → sandbox (`unshare -r`) | `uid=0(root)` · `0 1000 1` · `CapEff: 000001ffffffffff` · `/root`: `nobody` · `Operation not permitted` |
| [`./2-pid-namespace.sh`](2-pid-namespace.sh) | guest → sandbox (`unshare -r --pid --fork`) | `мой PID: 1` · но `1 systemd`, ~`180` PID · с `--mount-proc` только `ps -ef` (PID 1) |

**Вывод:** гарантирует «root» только над объектами своего namespace и свою нумерацию PID; не гарантирует
защиту от ядра (оно общее) и скрытие процессов без своего `/proc`.
