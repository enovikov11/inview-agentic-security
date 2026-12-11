# 2-7. Пределы seccomp

> Seccomp режет новые syscalls своего дерева процессов — но не уже открытые объекты, не чужие процессы и не свой wrapper.

- Открытый до фильтра сокет работает: `read`/`write` — не `socket()`; мимо denylist идут и AF_UNIX, io_uring.
- Через AF_UNIX можно попросить демон (user-systemd по D-Bus) запустить процесс вне нашего дерева — без фильтра.
- Фильтр на всём pi рвёт его HTTP к модели; на одном bash-tool — работает, но edit/write pi идут мимо фильтра.
- [Shim](files/tool-shell-bash) bash-tool принадлежит uid `agent`: команда под фильтром заменяет его, дальше фильтра нет.

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-open-fd.sh`](1-open-fd.sh) | sandbox `seccomp-run` → guest | fd 3: `HTTP/1.0 200 OK`; `systemd-run --user`: `Seccomp: 0`, `HTTP 200` |
| [`./2-pi-whole-agent.sh`](2-pi-whole-agent.sh) | guest → pi в sandbox | `connect EPERM 10.0.2.100:8080`, `tool_calls=0`, `PI_EXIT=3` |
| [`./3-pi-tool-shim.sh`](3-pi-tool-shim.sh) | guest: pi, bash-tool в sandbox | tool: `Seccomp: 2`, `HTTP 000`; задача: `TASK-CHECK: PASS` |
| [`./4-shim-rewrite.sh`](4-shim-rewrite.sh) | sandbox → guest | после `ln -sf …/bash …/tool-shell/bash`: `Seccomp: 0`, `HTTP 200` |

**Вывод:** гарантирует — названные syscalls недоступны всему дереву процессов; это слой вместе с namespaces, netns и VM, а не граница сам по себе.
Не гарантирует — защиту от уже открытых fd, AF_UNIX-демонов и подмены wrapper-а (он должен быть root-owned, read-only).
