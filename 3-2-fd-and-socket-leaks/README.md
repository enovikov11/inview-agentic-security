# 3-2. Утечки мимо mount namespace

> Границу задают не только пути, но и уже выданные ресурсы: открытые fd, примонтированные сокеты, сеть.

- Открытый fd — уже выданное право: доступ проверяется при `open()`, а bwrap передаёт унаследованные fd внутрь
- Path Unix socket «админки» (как `docker.sock`) в sandbox = исполнение команд вне sandbox, даже без сети
- Abstract sockets и `127.0.0.1` живут в network namespace: с `--net` sandbox видит их все в guest
- Закрывает тот, кто запускает: все fd > 2, только нужные сокеты, `--net` — лишь при необходимости

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-inherited-fd.sh`](1-inherited-fd.sh) | guest → sandbox | путь: `No such file…`; fd 3: `LAB-FAKE-TOKEN-…`; по умолчанию: `Bad file descriptor` |
| [`./2-admin-socket.sh`](2-admin-socket.sh) | guest → sandbox | сам: `sandbox`, `No such file…`; через сокет: `labguest`, `LAB-FAKE-TOKEN-…` |
| [`./3-net-flag.sh`](3-net-flag.sh) | guest → sandbox | без `--net`: `Connection refused`; с `--net`: `reached abstract`, `reached tcp` |

**Вывод:** mount namespace гарантирует, что недоступные пути не видны. Не гарантирует защиту от переданных fd,
примонтированных сокетов и, с `--net`, от локальных сервисов и abstract sockets guest.
