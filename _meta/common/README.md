# `_meta/common`: общие инструменты слайдов

Здесь лежит то, чем пользуются несколько слайдов или весь стенд. Файлы, нужные только одному слайду (скрипты
для гостя, исходники на C, конфиги, тексты задач), лежат в папке этого слайда, в `<слайд>/files/`.

| Путь | Где работает | Назначение |
|---|---|---|
| [`demo.sh`](demo.sh) | контейнер | подключается первой строкой каждого `<слайд>/N-*.sh`: перезапуск внутри `nix develop _meta`, `lab.env`, переход в папку слайда, хелперы `say`/`note`/`run`/`guest`/`guest_in`/`quiet`/`quiet_in`/`push`/`need_vm`/`need_inference`/`need_tiny`/`fresh_fixtures`/`fresh_vm` (API — в заголовке файла) |
| [`lab.env`](lab.env) | контейнер | все пути (`LAB_META`, `LAB_REPO`, `LAB_SCRIPTS`, `LAB_COMMON`, `LAB_CHECKS`, `LAB_DATA`…), порты, backend по умолчанию (`LAB_BACKEND=vllm`), имя и порт VM (`LAB_VM_NAME=lab`, `LAB_VM_SSH_PORT=2222`); его читают devShell, `demo.sh`, `_meta/checks/lib.sh` и все скрипты стенда |
| [`inference_relay.py`](inference_relay.py) | контейнер, `127.0.0.1:18080` | единственная точка, которую видит гость: `GET /v1/models`, `POST /v1/chat/completions`, `POST /v1/responses`. Маршрут выбирается по имени модели: `lab-model` → основной backend, `lab-tiny` → `:8090`, любое другое имя → 400 |
| [`toy_agent.py`](toy_agent.py) | контейнер (LLM-клиент) | игрушечный агент, ≈ 220 строк stdlib. Команды модели исполняет **только** в госте по SSH (`agent@127.0.0.1`, порт `LAB_VM_SSH_PORT`). `--direct` отправляет ту же команду без LLM, `--wrap` добавляет префикс-обёртку в госте |
| [`probe.py`](probe.py) | guest / sandbox | детерминированный тестер полномочий без LLM: ALLOWED / DENIED / INFO. Credentials только `stat()`, никогда не открывает |
| [`agent/`](agent/README.md) | guest | настоящий coding agent pi 1.8.0: `pi-run.sh`, независимый судья `task-check.sh`, обёртка `bwrap-pi.sh` |
| [`sandbox/`](sandbox) | guest | `agent-sandbox.sh` — bubblewrap-политика executor (workspace-only); слайды 3-1, 3-2, 3-3, 4-2. Credential broker — в `3-3-credential-broker/files/` |
| [`fixtures/`](fixtures/README.md) | guest (копия) | задача `textstats` и `TASK.md`, **фиктивные** секреты `LAB-FAKE-…`, README с инъекцией |

| [`seccomp/`](seccomp) | guest (собирается там `make`) | `seccomp-run.c` — учебная обёртка libseccomp (denylist сокетов, маскированное 32-битное сравнение аргумента), `sockdemo.c`; слайды 2-6, 2-7 |
| [`netlab/`](netlab) | guest (root) | сетевой стенд: `netlab.sh` (netns `labexec` + nftables + tinyproxy allowlist, свой PID ns, tmpfs поверх `/run/user` и `/run/nscd`), `labhttp.py` (тестовые HTTP-сервисы), `tinyproxy.conf`; слайды 3-4, 3-5 |
| [`prompt-policy/`](prompt-policy) | контейнер → guest | правило для system prompt, задача с инъекцией, `sweep.py` (прогоны lab-tiny по seed), `transcript.py`; слайды 4-1, 4-2 |

Назначение отдельных файлов — в их заголовках.

Файлы попадают в гостя только явной копией по SSH: через `_meta/scripts/vm-push.sh` и то, что построено поверх него
(`fixtures-reset.sh`, `agent-task.sh`, `push` из `demo.sh`). Общих каталогов у гостя нет.
