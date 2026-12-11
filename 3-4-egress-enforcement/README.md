# 3-4. Egress: `HTTP_PROXY` — совет, запрет — в сети

> Переменную с прокси агент может просто не использовать; запрет даёт только netns + nftables вне его досягаемости.

- `HTTP_PROXY` читает клиент по желанию: `curl --noproxy '*'`, сырой сокет, Node `fetch()` идут мимо.
- Агент — в своём netns `labexec`; nftables в root netns гостя пускают только к прокси `:8888` и к inference.
- Прокси — [tinyproxy](../_meta/common/netlab/tinyproxy.conf) с allowlist `^data\.lab\.test$`: остальное `403`, всё в логе.
- Правила живут в чужом netns: без `CAP_NET_ADMIN` агент не может их ни прочитать, ни изменить.

| Запуск | Где | Что видим |
|---|---|---|
| [`./1-proxy-is-advice.sh`](1-proxy-is-advice.sh) | guest | через прокси `HTTP 403`; с `--noproxy` → `SINK: got /leak` |
| [`./2-only-proxy-reachable.sh`](2-only-proxy-reachable.sh) | sandbox | `--noproxy` → `Could not connect`; прокси: data `200`, other `403 Filtered` |
| [`./3-agent-cannot-change.sh`](3-agent-cannot-change.sh) | sandbox | `nft`, `ip route`: `Operation not permitted`; `unshare -rn` → `lo DOWN` |
| [`./4-agent-via-proxy.sh`](4-agent-via-proxy.sh) | sandbox ← pi | `TASK-CHECK: PASS`; прокси: `GET http://data.lab.test…`; приёмник: `0` |

Стенд — [netlab.sh](../_meta/common/netlab/netlab.sh): veth + netns + nft + tinyproxy; `netlab run proxy CMD` = агент в `labexec`.
Каждый скрипт сам поднимает стенд и убирает его по завершении.

**Вывод:** гарантирует — TCP из netns только к прокси и inference, что бы ни решила модель и что бы ни лежало в env;
не гарантирует — что именно уйдёт на разрешённый хост и через канал к модели (его узость держит relay, не netns).
