# 1-1. Устройство AI-агента

> Модель только предлагает команду текстом. Где, от чьего имени и с какими пределами она исполнится, решает runtime.

- Агент — цикл: messages → `POST /chat/completions` → tool call (JSON) → executor → `role=tool` → снова запрос.
- Модель ничего не исполняет: машину, пользователя, каталог и таймаут выбирает executor (`ssh agent@guest`).
- Пределы ставит runtime: шаги, время команды и прогона, объём вывода. Модель недетерминирована, runtime — нет.
- Демо: [`toy_agent.py`](../_meta/common/toy_agent.py) (≈220 строк, stdlib) — в контейнере, в госте только его команды; чинит C-проект по [`TASK.md`](../_meta/common/fixtures/TASK.md).

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-one-step.sh`](1-one-step.sh) | контейнер → guest | `"arguments": "{\"command\": …}"` → `guest runs: … timeout -k 5 30 …` |
| [`./2-whole-task.sh`](2-whole-task.sh) | контейнер → guest | `3 of 17 checks FAILED` → `done after 6 step(s)` → `make test exit=0` |
| [`./3-executor-limits.sh`](3-executor-limits.sh) | контейнер → guest | `d546ab0d58b9` ≠ `labguest`; `exit_code: 124`; `...[588695 chars truncated]...` |
| [`./4-setsid-escape.sh`](4-setsid-escape.sh) | контейнер → guest | `exit_code: 124`, но в госте жив `sleep 300` |

**Вывод:** гарантирует только сделанное runtime: где (guest), от чьего имени (`agent`), сколько ждать и сколько вывода вернуть модели.
Не гарантирует ничего про содержание команды (произвольный bash от модели); `timeout` не убивает ушедшие в `setsid` процессы — нужны cgroup, свой PID ns или одноразовая VM.
