# 2-3. Net namespace и что остаётся общим

> Пустой net namespace — нулевая IP-сеть, но не изоляция от ядра, файлов и Unix-сокетов.

- `unshare -r --net`: только `lo` (DOWN), маршрутов нет — inference relay недоступен сразу.
- Unix-сокеты в ФС (D-Bus) net ns не закрывает; `/proc/sys/net/*` свой, большая часть `/proc/sys` — общая.
- Namespace — объект ядра: `lsns` показывает, какие из 8 у процесса свои, `nsenter` входит в них.
- Во всех состояниях одно и то же ядро (`boot_id`), фиктивный секрет читается — прятать надо явно.

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-net-namespace.sh`](1-net-namespace.sh) | guest → sandbox (`unshare -r --net`) | `lo DOWN` · `curl: (7) Failed to connect` · но `BusAddress=unix:path=/run/dbus/…` |
| [`./2-ipc-lsns-nsenter.sh`](2-ipc-lsns-nsenter.sh) | guest → sandbox (`--ipc`; `--net --uts`) | очередь SysV внутри не видна · `lsns`: свои `user uts net` · `nsenter` → `box` |
| [`./3-probe-matrix.sh`](3-probe-matrix.sh) | guest → sandbox (4 состояния) | `kernel.boot_id` одинаков · `SECRET ALLOWED` везде · `tcp:relay DENIED` только с `-n` |

Тестер полномочий: [probe.py](../_meta/common/probe.py), таблица: [files/probe-matrix.py](files/probe-matrix.py).

**Вывод:** гарантирует нулевую IP-сеть и свою видимость ресурсов; не гарантирует защиту от общего ядра
(каждый syscall), лимиты ресурсов, скрытие файлов, Unix-сокетов и унаследованных fd.
