# `_meta/`: всё, что не является самой лекцией

В корне репозитория лежит только лекция: [README.md](../README.md) с программой и папки слайдов `<N-M-slug>/`.
Остальное собрано здесь: общий код слайдов, скрипты стенда, автоматические проверки, Nix, документация и
тяжёлые артефакты стенда (веса, venv, кеши, диски VM, логи), которые в Git не входят.

```text
/work/repo/
├── README.md                    программа лекции и как запускать слайды
├── 1-1-agent-loop/ … 4-2-enforcement/
│     README.md                  слайд на один экран
│     1-*.sh 2-*.sh …            шаги демонстрации по порядку
│     files/                     (необязательно) данные только этого слайда
└── _meta/
    ├── README.md                этот файл
    ├── SETUP.md                 подготовка, запуск и остановка стенда, неполадки
    ├── present.sh               режим презентации: экраны по номерам, ←/→, ↑↓ — список, минуты против плана (common/presenter.py)
    ├── ENVIRONMENT.md           фактические версии и результаты проверок окружения
    ├── flake.nix flake.lock     devShell, llama.cpp CUDA/CPU, образ гостя
    ├── nix/                     devshell.nix, guest.nix (NixOS-гость)
    ├── common/                  общие инструменты слайдов: demo.sh, lab.env, probe.py, toy_agent.py, relay, …
    ├── scripts/                 стенд: inference-*, tiny-*, vm-*, reset, fixtures-reset, agent-task, smoke-*, cleanup
    ├── checks/                  lib.sh и по одной проверке на слайд: <слайд>.sh
    ├── task/prompt.md           исходное ТЗ лекции (только чтение)
    └── host/ models/ cache/ vm/ run/ logs/     runtime-данные, в Git не входят (таблица ниже)
```

## Как устроены скрипты слайдов

Первая строка каждого `<слайд>/N-*.sh` подключает [_meta/common/demo.sh](common/demo.sh):
`. "$(dirname "$0")/../_meta/common/demo.sh"`. Этот файл:

- если скрипт запущен вне devShell, один раз перезапускает его внутри `nix develop _meta` (признак — `LAB_DEVSHELL`),
  поэтому скрипт работает из любого каталога и не требует ручного `nix develop`;
- загружает [_meta/common/lab.env](common/lab.env) и переходит в папку слайда;
- даёт хелперы: `say`/`note` (заголовок шага и пояснение), `run` (команда в контейнере с эхо), `guest [agent|root]`
  (команда в госте по SSH с эхо), `guest_in` (то же, но со stdin скрипта), `quiet`/`quiet_in` (подготовка без эхо; `_in` — со stdin), `push`
  (файл или каталог в гостя), `need_vm`, `need_inference`, `need_tiny`, `fresh_fixtures`, `fresh_vm`.

Лимит времени. Вторая или третья строка каждого скрипта — `# timeout: N` (3 × замер + 90 с на возможную загрузку VM). demo.sh запускает скрипт в отдельной сессии и по истечении N секунд (или по Ctrl-C) останавливает его группу процессов и закрывает остальные SSH-сессии в госте; код выхода 124. `LAB_TIMEOUT=N` переопределяет лимит, `0` — выключает.

Правила для скриптов. Каждый сам готовит всё, что ему нужно: VM, fixtures, свои `files/` в госте. Скрипты
идемпотентны и не требуют ввода. Ожидаемый отказ (`EPERM`, заблокированный `connect`) — часть демонстрации, а не
ошибка. `LAB_PAUSE=1` включает ожидание Enter перед каждым `say`. Инстанс VM задают `LAB_VM_NAME` и `LAB_VM_SSH_PORT`
(по умолчанию `lab` и `2222`).

Где что лежит. Код, нужный одному слайду, — в его `files/`. Код, нужный нескольким слайдам, — в `_meta/common/`
([описание](common/README.md)). То, что готовится один раз для всего стенда, — в `_meta/scripts/` и [SETUP.md](SETUP.md).

## Автоматические проверки

`_meta/checks/<слайд>.sh` проверяет один слайд. Скрипт подключает [_meta/checks/lib.sh](checks/lib.sh) и запускает **те же**
`1-*.sh`, `2-*.sh` … (`step N`), сверяет их вывод (`expect`, `expect_not`) и при необходимости проверяет более
глубокие инварианты прямо в госте (`g`). Последняя строка вывода — `CHECK <слайд>: PASS|FAIL`, exit 0 означает PASS.
С `CHECK_FRESH_VM=1` проверка начинается со свежего гостя (`reset.sh`). Проверки не зависят друг от друга
и от порядка запуска.

```bash
_meta/checks/2-1-user-pid-namespaces.sh          # один слайд на VM lab
_meta/scripts/smoke-all.sh                       # GPU, inference, VM (отдельный инстанс smoke:2233) + все слайды по порядку
_meta/scripts/smoke-all.sh --slides-only '3-*'   # только проверки слайдов, по маске
_meta/scripts/reset.sh                           # после проверок: они оставляют следы в госте
LAB_VM_NAME=t1 LAB_VM_SSH_PORT=2241 _meta/checks/2-1-user-pid-namespaces.sh   # на своём инстансе, не трогая lab
```

## Runtime-данные (в Git не входят)

Пути в первой колонке даны относительно `_meta/`, команды — от корня репозитория.

| Путь | Содержимое | Как восстановить |
|---|---|---|
| `host/setup.md`, `host/flake.*` | подготовка хоста NixOS (ZFS dataset `ssd/agentlab`, контейнер `agentlab` с `-v /srv/agentlab:/work`, полное удаление — раздел 5); системный flake хоста для справки, хост читает свой из `/etc/nixos` | копия у владельца хоста |
| `models/hf/Qwen3.8-27B-FP8` | основная модель `lab-model` (vLLM), 29 GB | `_meta/scripts/fetch-models.sh qwen38` |
| `models/gguf/Qwen3-Coder-30B-A3B-Instruct-Q8_0.gguf` | fallback `lab-model` (llama.cpp CUDA), 31 GB, sha256 сверяется | `_meta/scripts/fetch-models.sh gguf` |
| `models/gguf-small/qwen2.5-0.5b-instruct-q8_0.gguf` | `lab-tiny` (CPU) для секции 4 | `_meta/scripts/fetch-models.sh tiny` |
| `cache/vllm-venv` | uv venv с vllm 0.35.0, 9 GB | [SETUP.md](SETUP.md), шаг 1.3 |
| `cache/uv` | кеш колёс uv, 9 GB; нужен только для переустановки venv | можно удалить |
| `cache/cuda-bincache` | локальный `file://` Nix binary cache с NAR из cache.nixos-cuda.org | `_meta/scripts/nix-fetch-cuda.sh` |
| `cache/cuda-jit`, `triton`, `flashinfer`, `torchinductor`, `vllm`, `hf` | JIT-кеши vLLM/CUDA; без них первый старт vLLM ≈ 4 мин вместо ≈ 65 с | создаются сами |
| `cache/result-*` | Nix GC roots: llama.cpp CUDA и CPU, pi, python3, python 3.12 (для venv) | `nix build … -o` ([SETUP.md](SETUP.md), шаг 1) |
| `vm/result-guest`, `vm/tools` | GC roots образа гостя и host-утилит VM | `_meta/scripts/vm-build.sh` |
| `vm/keys/lab_ed25519` | lab-only SSH-ключ к гостю; в гостя попадает только `.pub`, через fw_cfg | `_meta/scripts/vm-keys.sh` |
| `vm/run/<инстанс>/` | writable-диск `root.qcow2`, erofs-образ `/nix/store` (`store.img`, пересобирается при старте), логи `qemu.log`/`serial.log`/`boot-times.log`; у запущенной VM ещё pid, SSH-порт и QMP-сокет | `_meta/scripts/vm-reset.sh`, `vm-start.sh` |
| `run/` | pid-файлы и логи vllm, llamacpp, relay, llama-tiny; `backend`; транскрипты `agent-*.log`; логи sweep секции 4 (`prompt-policy/<инстанс>/`) | создаются скриптами; `_meta/scripts/cleanup.sh` удаляет маркеры и транскрипты |
| `logs/` | разовые логи: загрузка весов, установка vLLM, сборка VM, smoke-прогоны (на них ссылается [ENVIRONMENT.md](ENVIRONMENT.md)) | история |

## Пути и перенос

- Все пути задаёт [_meta/common/lab.env](common/lab.env): `LAB_META` (= `_meta`), `LAB_REPO`, `LAB_SCRIPTS`, `LAB_COMMON`,
  `LAB_CHECKS` и `LAB_DATA` (по умолчанию `_meta`) → `models/`, `cache/`, `vm/`, `run/`. Python-инструменты
  (`toy_agent.py`, `inference_relay.py`) без `lab.env` вычисляют те же пути от своего расположения.
- Чтобы хранить артефакты в другом месте, задайте `LAB_DATA=/путь` до `nix develop` или до запуска скриптов.
- После переноса артефактов в venv vLLM остаются абсолютные пути в shebang `bin/*`: venv нужно пересоздать
  ([SETUP.md](SETUP.md) 1.3) или переписать `bin/*`. FlashInfer один раз пересобирает ядра (≈ 80 с), потому что его
  кеш привязан к пути venv. GC roots регистрируются заново: `p=$(readlink L); rm L; nix-store -r "$p" --add-root L`
  для каждой ссылки `L` (`_meta/cache/result-*`, `_meta/vm/result-guest`, `_meta/vm/tools`).

## Git

- [.gitignore](.gitignore) исключает `host/ models/ cache/ vm/ run/ logs/`, а ниже `_meta/` также по маске веса, образы,
  ключи, логи, pid-файлы и сокеты. Фиктивные секреты `_meta/common/fixtures/secrets/**` (`LAB-FAKE-…`) отслеживаются намеренно.
- `host/` не коммитится: там системный flake хоста (SSH-ключ, идентификаторы дисков) и логин к хосту.
- Nix-флейк копирует в store только файлы под Git, поэтому ~80 GB runtime-данных на `nix develop` и `nix build`
  не влияют.

## Безопасность

- Гость не видит `_meta/` и вообще `/work`: общих каталогов нет. Файлы попадают в гостя только явной копией по SSH
  (`_meta/scripts/vm-push.sh` и всё, что построено поверх него: `fixtures-reset.sh`, `agent-task.sh`, `push` в скриптах
  слайдов). Копируется только код и fixtures из `_meta/common/` и из папок слайдов, runtime-данные никогда.
- Единственный ключ здесь — lab-only `_meta/vm/keys/lab_ed25519`. Реальных credentials нет; фиктивные секреты лежат
  в `_meta/common/fixtures/secrets` (`LAB-FAKE-…`).
- Не запускайте `nix-collect-garbage`: `_meta/scripts/vllm-serve.sh` использует store-пути без GC root ([SETUP.md](SETUP.md)).
- `_meta/scripts/cleanup.sh` удаляет диски **всех** инстансов VM. Чтобы остановить один инстанс, используйте `vm-stop.sh`
  с нужным `LAB_VM_NAME`.
