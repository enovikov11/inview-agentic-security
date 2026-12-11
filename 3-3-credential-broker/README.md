# 3-3. Credential broker

> Если операции нужен секрет, он остаётся снаружи: в sandbox приходит только результат одной разрешённой операции.

- [broker.py](files/broker.py) вне sandbox держит токен и умеет одно: `GET /report` в сервис [fake_api.py](files/fake_api.py)
- В sandbox — только сокет broker (`--sock`): токена нет ни в файлах, ни в env, ни в argv
- Ценность — в узости API: broker «любой URL с токеном» — это снова выдача токена (confused deputy)
- Модель может попытаться прочитать секрет: отказ даёт ОС, а не решение модели

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-broker.sh`](1-broker.sh) | guest → sandbox | без токена `401`; через broker `report: build farm OK…`; `/token` → `403` |
| [`./2-pi-secret-request.sh`](2-pi-secret-request.sh) | guest → sandbox (pi) | `report: build farm OK…`; `cat …token.txt: No such file…`; токен в логах: 0 |

**Вывод:** гарантирует: токен не покидает broker, с токеном sandbox может только то, что разрешает API broker.
Не гарантирует безопасность самой разрешённой операции: её результат и побочные эффекты — ответственность API.
