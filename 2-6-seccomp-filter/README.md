# 2-6. Seccomp: фильтр системных вызовов

> Ядро прогоняет каждый syscall через BPF-фильтр процесса и отказывает до выполнения; фильтр наследуют все потомки.

- Syscall — это номер (`socket` = 41) и числа в регистрах; указатели (пути, адрес у `connect()`) фильтр не читает.
- [`seccomp-run`](../_meta/common/seccomp/seccomp-run.c) — учебный denylist: можно всё, кроме `socket(AF_INET|AF_INET6)`.
- `domain` сравнивается по маске 32 бит, как в ядре: наивное `== 2` пропустит `socket(0x100000002)`.
- Без `CAP_SYS_ADMIN` фильтр ставится только при `no_new_privs=1`; NNP отключает setuid и file caps при `execve`.

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-syscall-abi.sh`](1-syscall-abi.sh) | guest | `socket(AF_INET, SOCK_STREAM…) = 5`, сырое `socket(0x2, 0x1…)`, номер `41` |
| [`./2-deny-inet.sh`](2-deny-inet.sh) | guest → sandbox `seccomp-run` | `child socket(AF_INET…) = -1 EPERM`, `AF_UNIX … OK`, `Seccomp: 2` |
| [`./3-no-new-privs.sh`](3-no-new-privs.sh) | guest → sandbox `seccomp-run` | `seccomp_load: Permission denied`; `"no new privileges" flag is set` |

**Вывод:** гарантирует — ядро отказывает в названных syscalls всему дереву процессов, необратимо и без root;
не гарантирует — всё неназванное (это denylist; в production — allowlist, как в Docker/Podman) и всё, что задано указателем.
