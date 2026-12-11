# 1-2. Какие полномочия получает агент

> Shell tool — это не «одна функция», а все полномочия пользователя, от имени которого работает executor.

- Executor: `uid=1000(agent)`, `CapEff=0`, но `NoNewPrivs=0`, `unshare(CLONE_NEWUSER)` разрешён, namespaces общие.
- Задаче (починить `textstats`) не нужны секреты, чужие процессы и сеть — но shell tool их и не ограничивает.
- Проверяем мимо модели (`--direct`, [probe.py](../_meta/common/probe.py)): «модель не стала читать секрет» ничего не доказывает.
- Права Unix-пользователя разделяют людей, а не задачу агента от всего остального, что может этот пользователь.

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-shell-tool-rights.sh`](1-shell-tool-rights.sh) | контейнер → guest (`toy_agent --direct`) | `uid=1000(agent)` · `LAB-FAKE-TOKEN-…` · `FAKE internal admin panel` · `lab-model` |
| [`./2-probe-baseline.sh`](2-probe-baseline.sh) | guest, agent (`probe.py --expect`) | `ALLOWED tcp:10.0.2.100:8080` · `DENIED tcp:10.0.2.2:22` · `EXPECT OK: 13/13` |
| [`./3-no-creds-in-guest.sh`](3-no-creds-in-guest.sh) | контейнер (QEMU) + guest, root | `'/root/.claude': No such file or directory` · `.claude*`: `0` · общих каталогов: `0` |

**Вывод:** гарантирует — executor не root и заперт в VM: credentials Claude и файлы контейнера недостижимы, наружу только relay к inference;
не гарантирует — всё, что доступно `agent` в госте (секреты в HOME, podman-сокет, чужие argv, loopback-сервисы, inference API), доступно модели.
