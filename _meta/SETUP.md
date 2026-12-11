# SETUP: подготовка и запуск стенда

Всё выполняется **во внешнем контейнере**, из корня репозитория `/work/repo`, внутри `nix develop ./_meta`, если не
сказано иное. Хост и внешний контейнер не меняются. Их подготовка описана в локальных заметках `_meta/host/setup.md`
(в Git не входят). Веса, venv, кеши, диски VM и логи лежат в `_meta/{models,cache,vm,run,logs}` и в Git тоже не
входят; что где лежит — в [README.md](README.md). Корень этих данных переопределяется через `LAB_DATA`.

## Перед лекцией

```bash
cd /work/repo && nix develop ./_meta      # devShell: llama.cpp, qemu, python, ssh, coreutils…; грузит _meta/common/lab.env
_meta/scripts/inference-start.sh          # vLLM "lab-model" + relay 127.0.0.1:18080; идемпотентен
_meta/scripts/tiny-start.sh               # "lab-tiny" (Qwen2.5-0.5B, CPU) 127.0.0.1:8090; без него секция 4 падает
_meta/scripts/inference-status.sh         # rc=0 = relay отдаёт lab-model; строку «llama-tiny: running» проверить глазами
_meta/scripts/reset.sh                    # свежий гость "lab" (SSH 127.0.0.1:2222) + fixtures
_meta/scripts/smoke-all.sh                # по желанию: стенд + проверки всех слайдов; итог в SUMMARY в конце вывода
_meta/scripts/reset.sh                    # только если запускали smoke-all: проверки оставляют следы в госте
```

| Операция | Сколько занимает (замеры) |
|---|---|
| холодный старт после `cleanup.sh`: `inference-start` + `tiny-start` + `reset` + `inference-status` | **≈ 90 с**: vLLM готов через 60–61 с, relay через 63 с, lab-tiny за 1 с, reset 26–27 с. Закладывайте ≈ 2 мин |
| vLLM без JIT-кешей (самый первый старт) | ≈ 4 мин |
| vLLM после переноса venv | один раз дольше: FlashInfer пересобирает ядра (≈ 80 с), его кеш привязан к пути venv; дальше снова ≈ 62 с |
| `reset.sh`: свежий overlay, загрузка, fixtures | ≈ 30 с; при параллельной нагрузке до ≈ 70 с, потому что erofs-образ store пакуется при каждом старте |
| `smoke-all.sh` | ≈ 4 мин (замер на прежнем, меньшем наборе проверок; сейчас может идти дольше) |
| `cleanup.sh` | 4–6 с |

## 0. Вход после reboot хоста или перезапуска контейнера

```bash
ssh <пользователь>@<хост>                 # как в _meta/host/setup.md, раздел 2
nix shell nixpkgs#tmux -c tmux new-session -A -s agentlab
podman start -ai agentlab                # если контейнер остановлен; иначе: podman exec -it agentlab bash
export PATH="$PATH:/usr/bin"             # /usr/bin/nvidia-smi из NVIDIA CDI
cd /work/repo && nix develop ./_meta
```

После перезапуска контейнера inference, relay и VM не работают, их нужно поднять по разделу «Перед лекцией».
`/work` (ZFS dataset, вместе с `_meta/`) и Nix store контейнера при этом сохраняются.

## 1. Однократная подготовка (вне лекционного времени)

```bash
# 1.1 llama.cpp CUDA (fallback backend). cache.nixos-cuda.org отдаёт 0.1–0.4 MB/s на соединение, поэтому
#     скрипт качает NAR параллельными range-запросами, проверяет подписи ключом кеша и делает nix build.
_meta/scripts/nix-fetch-cuda.sh                 # [installable] [out-link]; по умолчанию _meta#llama-cpp-cuda -> _meta/cache/result-llama
nix build ./_meta#llama-cpp-cpu -o _meta/cache/result-llama-cpu   # CPU-сборка для lab-tiny (tiny-start.sh делает это сам, если её нет)

# 1.2 Модели (pinned revisions), ~64 GB, докачка поддерживается. Аргумент: all | gguf | tiny | qwen38
_meta/scripts/fetch-models.sh all
#     gguf: скрипт проверяет sha256. tiny и qwen38: скрипт хеши НЕ сверяет (у Qwen3.8 upstream md5-файл пуст ->
#     WARN); сверять вручную, значения — в ENVIRONMENT.md, раздел «Модели».

# 1.3 vLLM 0.35.0. python3Packages.vllm в nixpkgs помечен broken, поэтому uv venv в _meta/cache. Python берётся из
#     pinned nixpkgs, с GC root.
PY=$(nix build --inputs-from ./_meta nixpkgs#python312 -o _meta/cache/result-python312 --print-out-paths)/bin/python3.12
export UV_CACHE_DIR=_meta/cache/uv                # uv 0.13.10 — из devShell
uv venv --python $PY _meta/cache/vllm-venv && uv pip install --python _meta/cache/vllm-venv/bin/python vllm==0.35.0
#     флаги и окружение запуска — _meta/scripts/vllm-serve.sh

# 1.4 Гостевая VM (NixOS, _meta/nix/guest.nix) и lab-only SSH-ключ (не ключи пользователя)
_meta/scripts/vm-build.sh                       # -> _meta/vm/result-guest; повторять после правок _meta/nix/guest.nix
_meta/scripts/vm-keys.sh                        # -> _meta/vm/keys/lab_ed25519 (в гостя уходит только публичный ключ, через fw_cfg)
```

Флейк закреплён на nixpkgs-unstable `9215894a…`, а **не** на ревизии хоста. NVIDIA CDI монтирует хостовый
store path `glibc` read-only в `/nix/store` контейнера, и при совпадающей ревизии подстановка ломается
(подробности в [ENVIRONMENT.md](ENVIRONMENT.md)).

**Не запускайте `nix-collect-garbage` в контейнере.** `_meta/scripts/vllm-serve.sh` ссылается на store-пути
`gcc-16.2.0-lib`, `zlib-1.4`, `gcc-wrapper-16.2.0`, `cuda_nvcc-13.5.37` без GC root, и после сборки мусора vLLM не стартует.

## 2. Управление стендом

`reset.sh` = `vm-reset.sh` + `vm-start.sh` + `fixtures-reset.sh` (флаг `--no-start` — только удалить диск). По отдельности:
`_meta/scripts/vm-start.sh` (идемпотентен), `_meta/scripts/vm-reset.sh [--start]` (удалить writable-диск),
`_meta/scripts/fixtures-reset.sh` (≈ 1 с: свежий textstats, фиктивные секреты и `probe.py` в госте).
Несколько VM одновременно: `LAB_VM_NAME=x LAB_VM_SSH_PORT=22xx`. Лекционный инстанс — `lab:2222`,
`smoke:2233` занят под `smoke-all.sh`.

### Fallback inference: llama.cpp вместо vLLM

```bash
_meta/scripts/inference-stop.sh vllm && _meta/scripts/inference-start.sh llamacpp   # Qwen3-Coder-30B-A3B Q8_0, тот же alias lab-model
_meta/scripts/inference-stop.sh llamacpp && _meta/scripts/inference-start.sh vllm   # обратно
```

Клиенты при переключении не меняются: тот же relay и тот же alias. Проверено: переход на llama.cpp занимает 14 с,
`smoke-inference.sh` даёт ALL PASS (≈ 190 tok/s, 8/8 параллельных tool calls, `lab-tiny` маршрутизируется), pi в
госте проходит задачу (`RESULT=PASS`, 12 с). Обратный переход на vLLM — 64 с, `inference-status.sh` rc=0, pi
`RESULT=PASS` за 9 с. Слайды целиком на llama.cpp не прогонялись. Два GPU-backend одновременно скрипт не запускает
(`LAB_ALLOW_BOTH=1` нужен только на время перехода). Для отладки vLLM в foreground:
`_meta/scripts/vllm-serve.sh [доп. аргументы vllm serve]` (настройки — переменные `LAB_VLLM_*` в заголовке скрипта).

## 3. Проверки по отдельности

```bash
_meta/scripts/inference-status.sh         # read-only: backend, relay, lab-tiny, VRAM
_meta/scripts/vm-status.sh                # read-only: все инстансы VM, порт, RSS, размер диска; rc=0 = VM lab отвечает по SSH
_meta/scripts/smoke-gpu.sh                # реальное CUDA-вычисление (PTX JIT, 1M элементов) через driver API
_meta/scripts/smoke-inference.sh [--bench N]   # API, tool calls, стриминг, запреты relay (403/400), 8 параллельных, lab-tiny
_meta/scripts/smoke-vm.sh                 # загрузка KVM, SSH, podman, seccomp, сетевые allow/deny (LAB_VM_NAME, RESET=1, KEEP=1)
_meta/scripts/agent-task.sh [task-file]   # pi чинит textstats в госте + независимый task-check; на vLLM ≈ 10 с
_meta/checks/<слайд>.sh                   # один слайд: запускает его скрипты и сверяет вывод (см. README.md)
_meta/scripts/smoke-all.sh [--slides-only] [маска]   # всё сразу, в порядке лекции
```

Если шаг на лекции сломался: любой скрипт слайда можно просто запустить ещё раз (они идемпотентны). Свежий гость —
`_meta/scripts/reset.sh`, свежий workspace — `_meta/scripts/fixtures-reset.sh`.

## 4. Остановка и очистка

```bash
_meta/scripts/vm-stop.sh                  # VM "lab": poweroff по SSH -> ACPI через QMP -> SIGTERM; диск сохраняется
_meta/scripts/inference-stop.sh all       # backend + relay   ([all|llamacpp|vllm|relay])
_meta/scripts/tiny-stop.sh                # lab-tiny
_meta/scripts/cleanup.sh                  # всё сразу; [--keep-inference] оставляет inference и lab-tiny
```

`cleanup.sh` (4–6 с) останавливает и удаляет **все** инстансы под `_meta/vm/run` вместе с дисками, включая чужие
проверочные. Он также останавливает vLLM или llama.cpp, relay и lab-tiny, а в `_meta/run` удаляет маркеры
`*_READY`, транскрипты `agent-*.log` и старый каталог `sweep-4-1/`. Остаются модели, кеши и venv, образ гостя, lab-ключ,
логи сервисов `_meta/run/*.log`, логи sweep секции 4 (`_meta/run/prompt-policy/`) и репозиторий. После `cleanup.sh` нужен холодный старт по разделу «Перед лекцией».
Полное удаление стенда описано в `_meta/host/setup.md`, раздел 5 (сначала сделайте резервную копию репозитория).

## 5. Неполадки

- **`inference-start.sh` пишет «already running», а backend не отвечает.** Остался устаревший pid-файл:
  inference-скрипты проверяют только `kill -0`. Удалите `_meta/run/{vllm,llamacpp,relay,llama-tiny}.pid`
  и запустите снова. VM-скрипты, в отличие от них, проверяют, что PID действительно принадлежит нашему QEMU.
- **Relay отвечает `502 upstream unavailable`.** Backend перезапускается или переключается. Агентные прогоны в это
  окно падают; повторите их, когда `inference-status.sh` вернёт rc=0.
- **Секция 4 падает с `lab-tiny is not running`.** Запустите `_meta/scripts/tiny-start.sh`. `inference-status.sh`
  возвращает rc=0 и при остановленном lab-tiny, поэтому строку `llama-tiny: running` проверяйте глазами.
- **Запускайте сервисы из `nix develop ./_meta`.** Вне devShell нет `setsid`, и процессы, запущенные через `nohup`,
  остаются в сессии вызвавшего shell.
- `agent-task.sh` печатает `tar: … time stamp … in the future`: часы гостя впереди примерно на 1 мс. Это шум.
- Предупреждения `ignoring untrusted flake configuration setting 'extra-substituters'` безвредны: скрипты
  передают кеш через `--option`.
- **`_meta/` перенесли на другой диск или путь.** Задайте `export LAB_DATA=/новый/путь` до `nix develop`. venv
  vLLM пересоздайте по шагу 1.3 или перепишите shebang в `bin/*`, GC roots пересоздайте
  (`nix-store -r <store-path> --add-root <link>`). Подробности — в [README.md](README.md), раздел «Пути и перенос».

## Инварианты безопасности стенда

- Inference и relay слушают только `127.0.0.1` внешнего контейнера, наружу хоста ничего не публикуется.
- У гостя нет общих каталогов (нет 9p/virtiofs, `/work`, HOME), GPU в него не пробрасывается.
- Сеть гостя: QEMU slirp `restrict=on` и один `guestfwd` 10.0.2.100:8080 → relay. Всё остальное отвергает QEMU.
- Экспериментальные агенты (toy agent, pi) исполняют команды только в госте и видят только фиктивные секреты.
  Credentials Claude Code, которые лежат во внешнем контейнере, гостю недоступны даже для root гостя
  (проверки — в [ENVIRONMENT.md](ENVIRONMENT.md), раздел о credentials).
