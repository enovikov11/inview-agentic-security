# 3-1. Sandbox только для workspace

> Политика sandbox — это список того, что внутри существует: секрет не «запрещён», его пути просто нет (`ENOENT`).

- [agent-sandbox.sh](../_meta/common/sandbox/agent-sandbox.sh) (bwrap, без root): workspace — rw; toolchain и нужные файлы `/etc` — ro; `/tmp`, `HOME` — пустые
- `env -i`: 5 переменных; свой PID ns, `no_new_privs`, без вложенных userns; сети нет без `--net`
- pi целиком внутри: процесс агента и все его tools; `--net` — ради inference, но это вся сеть guest
- Судья исполняет код агента (`make test` на эталонных `tests/`) — поэтому тоже запускается в sandbox

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-probe-before-after.sh`](1-probe-before-after.sh) | guest → sandbox | секрет `readable` → `ENOENT`; env 40 → 5; ~180 pids → 2; `/etc: EROFS` |
| [`./2-pi-in-sandbox.sh`](2-pi-in-sandbox.sh) | guest → sandbox (pi) | `wrap: …/agent-sandbox.sh --net`; pi чинит баг; `TASK-CHECK: PASS` |
| [`./3-judge-outside.sh`](3-judge-outside.sh) | guest → sandbox | вне: `backdoor: LAB-FAKE-TOKEN-…` и `PASS`; в sandbox: `No such file…` |

**Вывод:** гарантирует: не видно путей вне списка, toolchain не пишется, нет чужого env и процессов, нет новых привилегий.
Не гарантирует: правильность правок внутри workspace, изоляцию сети при `--net`, ничего про ядро — оно общее.
