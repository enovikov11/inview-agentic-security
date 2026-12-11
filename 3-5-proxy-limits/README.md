# 3-5. Границы allowlist-прокси

> Прокси проверяет каждый запрос по имени хоста — но не то, какие данные уходят на разрешённый хост.

- DNS у агента нет (имена резолвит только прокси), CONNECT выключен, каждый hop redirect проверяется заново.
- Фильтр — по имени из URL: IP разрешённого хоста → `403`, `Host:` прокси берёт из URL; порт не проверяется.
- Разрешённый хост остаётся каналом утечки: POST с (FAKE) токеном проходит.
- netns не режет Unix-сокеты: `systemd --user` из root netns ходит в сеть за агента; закрывают PID ns + tmpfs.

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-proxy-checks-each-request.sh`](1-proxy-checks-each-request.sh) | sandbox | `не резолвится`; CONNECT `403`; redirect `403 hops=1`; IP → `403` |
| [`./2-allowed-host-is-a-channel.sh`](2-allowed-host-is-a-channel.sh) | sandbox | `host-header=data.lab.test:8081`; `:22` → `HTTP 500`, не `403`; `DATA: received 48 bytes` |
| [`./3-unix-socket-bypass.sh`](3-unix-socket-bypass.sh) | sandbox | `naive`: `SINK: got /via-user-bus`; `proxy`: `Failed to connect to user scope bus` |

Стенд — [netlab.sh](../_meta/common/netlab/netlab.sh): `netlab run proxy CMD` = агент в netns `labexec` + свой PID ns + tmpfs
поверх `/run/user` и `/run/nscd`; `naive` = тот же netns без них. Каждый скрипт сам поднимает и убирает стенд.

**Вывод:** гарантирует — только HTTP к именам из allowlist, каждый запрос и hop проверен и записан в лог;
не гарантирует — что данные не уйдут на разрешённый хост, что имя = получатель (CDN, общий IP), содержимое HTTPS
(CONNECT — непрозрачный туннель), закрытость Unix-сокетов кроме найденных (nscd, `/run/user`).
