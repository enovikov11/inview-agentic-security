# `_meta/common/agent`: настоящий coding agent `pi` в гостевой VM

`pi` = nixpkgs `pi-coding-agent` 1.8.0 (store path `/nix/store/wzmf1wxknnjdpcdfrhj7xa2syg7iirr5-pi-coding-agent-1.8.0`,
тот же для pinned nixpkgs `9215894` из `flake.lock`). Встроенные инструменты: `read`, `bash`, `edit`, `write`.
Запускается **только в госте**; inference — снаружи, в контейнере, через relay `http://10.0.2.100:8080/v1`
(единственный маршрут из гостя), модель `lab-model`, ключ фиктивный.

| Файл | Сторона | Назначение |
|---|---|---|
| `pi-run.sh <workdir> <prompt-file> [log]` | guest | headless `pi`: `env -i`, одноразовый config/HOME/TMPDIR, cwd=workdir, транскрипт + exit code |
| `task-check.sh <workdir> [pristine]` | guest | независимый судья: tests/Makefile не тронуты, `make test` на чистой копии → `TASK-CHECK: PASS/FAIL` |
| `bwrap-pi.sh <workdir> <cfg> -- cmd` | guest | проверенная bubblewrap-обёртка всего процесса `pi` (WRAP) |
| `models.json`, `settings.json`, `system-append.md` | — | шаблоны конфигурации (без секретов) и добавка к system prompt |
| `pi-transcript.py` | guest | JSONL-события `pi --mode json` → читаемый транскрипт + `PI_SUMMARY` |
| [`_meta/scripts/agent-task.sh`](../../scripts/agent-task.sh) | контейнер | свежая копия textstats в госте → `pi-run.sh` → `task-check.sh`, лог в `$LAB_RUN/agent-<ts>.log` |

## Запуск (из `/work/repo`, внешний контейнер; VM `$LAB_VM_NAME` запущена)

```sh
_meta/scripts/agent-task.sh                             # без обёртки
AGENT_WRAP='/home/agent/agent/bwrap-pi.sh @WORKDIR@ @CFG@ --' _meta/scripts/agent-task.sh   # весь pi в bwrap
PI_SHELL=/home/agent/lab/sbx-shell.sh _meta/scripts/agent-task.sh   # только bash-tool в песочнице; shim создаётся
                                                                    # в госте заранее, см. «Примеры PI_SHELL» ниже
```
Последняя строка: `[agent-task] RESULT=PASS|FAIL pi_exit=N wall=Ns backend=...`; exit 0 только при PASS.

## Как именно запускается pi (pi-run.sh)

```sh
env -i -C <workdir> PATH=<store>/sw/bin HOME=<cfg>/home TMPDIR=<cfg>/tmp LANG=C.UTF-8 \
    PI_CODING_AGENT_DIR=<cfg>/agent PI_OFFLINE=1 \
  pi --print --mode json --offline --no-session --provider lab --model lab-model --thinking off \
     --tools read,bash,edit,write --no-extensions --no-skills --no-prompt-templates --no-themes \
     --no-context-files --no-mcp --no-approve --append-system-prompt "<system-append.md>" -- "<TASK>"
```
- провайдер: `<cfg>/agent/models.json` (`api: openai-completions`, `baseUrl` из `PI_BASE_URL`, `apiKey` фиктивный,
  `thinkingFormat: qwen-chat-template` → `--thinking off` шлёт `chat_template_kwargs.enable_thinking=false`,
  любой другой уровень — `true` (проверено захватом тела запроса локальным HTTP-сервером в госте;
  в теле также `max_tokens`, `temperature 0.7, top_p 0.8, top_k 20` из `samplingParams`).
  Qwen3-Coder (llama.cpp) этот флаг игнорирует, для Qwen3.x на vLLM он включает/выключает reasoning);
- `PI_CODING_AGENT_DIR` / `--agent-dir` переносит конфиг, `HOME` тоже одноразовый: реальный `~` не читается pi;
- max turns у pi нет — ограничение `PI_TIMEOUT` (600 с) через `timeout -k 10`;
- переменные: `PI_BASE_URL PI_MODEL PI_THINKING PI_TOOLS PI_TIMEOUT PI_CONTEXT PI_MAX_TOKENS PI_SHELL WRAP`.

## Что нужно pi внутри контейнера / netns / песочницы

1. `/nix/store` read-only (pi = node + bundle; bash, gcc, make, coreutils — всё по абсолютным store-путям);
2. `/bin/sh` (make), `/usr/bin/env` (shebang), `/etc/passwd`, `/etc/group` — read-only;
3. writable `<workdir>` и writable `<cfg>` (config, HOME, TMPDIR; pi-run.sh создаёт его в `/tmp`);
4. TCP до `10.0.2.100:8080` — **сам pi** ходит в inference. Его `bash`-tool наследует ту же сеть,
   поэтому «нулевая сеть у executor» достигается только выносом tool-shell отдельно (`PI_SHELL`), а не обёрткой всего pi.

Две схемы обёртки:
- `WRAP=<префикс>` — оборачивает **весь процесс pi**; `@WORKDIR@`/`@CFG@` подставляются. У pi и его инструментов
  одна граница и одна сеть (нужна для inference).
- `PI_SHELL=<исполняемый файл>` → `settings.json: shellPath`; pi запускает `$PI_SHELL -c <команда>` для каждого
  `bash`-вызова. Pi (node + HTTP к модели) остаётся снаружи, shell-команды — внутри. **Но** `read`/`edit`/`write`
  выполняются в самом процессе pi и этой границей не покрыты — для них нужна обёртка всего pi или `--tools bash`.
  Кроме того, агент может переписать сам shim-файл, если тот доступен ему на запись.

Примеры `PI_SHELL` (гость; пути — те, куда слайд скопировал файлы):
```sh
# seccomp (секция 2):        exec /home/agent/sc/seccomp-run -q --deny-inet -- /run/current-system/sw/bin/bash "$@"
# bwrap-песочница (секция 3): exec /home/agent/lab/sandbox/agent-sandbox.sh "$PWD" -- bash "$@"
```

## Проверено 2026-12-11 (гость `pi`, backend llama.cpp Qwen3-Coder-30B-A3B Q8_0, textstats)

| Режим | Результат | tool calls | pi wall |
|---|---|---:|---:|
| без обёртки, 4 прогона на свежих копиях | 4/4 PASS | 12–15 | 11.4–18.8 с |
| `WRAP=bwrap-pi.sh` (весь pi в bwrap, `--unshare-all --share-net`) | PASS | 13 | 15.5 с |
| `WRAP=podman run --rm -i --userns=keep-id -v /nix/store:/nix/store:ro -v @WORKDIR@… localhost/labbox:latest` | PASS | 14 | 32.0 с |
| `PI_SHELL` → `seccomp-run --deny-inet` (12 bash-команд прошли через фильтр, curl внутри: rc=7) | PASS | 17 | 14.0 с |
| `PI_SHELL` → `_meta/common/sandbox/agent-sandbox.sh` (без сети, HOME пуст) | PASS | 17 | 14.8 с |
| `WRAP=seccomp-run --deny-inet --` (фильтр на ВЕСЬ pi) | ожидаемый отказ: `connect EPERM 10.0.2.100:8080`, `PI_EXIT=3` | 0 | 6.6 с |

Последняя строка показывает разницу «нулевая сеть у executor» vs «у агента есть канал к inference»:
фильтр на весь pi отрезает и модель; фильтр через `PI_SHELL` — только shell-команды.
`pi --print` сам возвращает 0 даже при ошибке провайдера — `pi-run.sh` превращает финальный `stop=error` в exit 3.

Повтор из свежей VM (`vm-reset.sh --start`, 15:27 UTC, llama.cpp): без обёртки PASS (19 calls, 49.6 с), bwrap PASS
(15 calls, 41.9 с) — GPU в этот момент делили с прогревом vLLM, отсюда время.

**vLLM (default с 15:33 UTC: Qwen/Qwen3.8-27B-FP8, тот же alias `lab-model`), та же VM:**

| Режим | Результат | tool calls | pi wall |
|---|---|---:|---:|
| без обёртки, `--thinking off`, 3 прогона | 3/3 PASS | 9, 9, 9 | 7.4 / 7.8 / 8.0 с |
| `PI_THINKING=medium` (reasoning виден в транскрипте как `[thinking]`) | PASS | 10 | 27.1 с |
| `WRAP=bwrap-pi.sh` | PASS | 8 | 6.9 с |
| `PI_SHELL` → `seccomp-run --deny-inet` (4 bash-команды через фильтр) | PASS | 9 | 8.2 с |
| `WRAP=podman run … localhost/labbox:latest` | PASS | 9 | 29.2 с |

Рекомендация для лекции: `--thinking off` (по умолчанию) — в 3.5 раза быстрее при том же результате.
Qwen3.8 на vLLM делает параллельные tool calls (turns < tool calls) и сначала читает, потом правит.

Типичный ход: `ls`/`cat` → `make test` (падает: `count_words("hello world")` = 1) → `edit src/stats.c`
(досчитать последнее слово после цикла) → `make test` → `ALL TESTS PASSED`. Одна `tool_error` в каждом прогоне —
это первый, ожидаемо падающий `make test`.
Podman: образ надо один раз загрузить в госте: `podman load -i /etc/lab/images/labbox.tar`.

Docs (в store): `lib/node_modules/pi-monorepo/docs/{models.md,models-configuration.md,json.md,settings.md,environment-variables.md}`.
