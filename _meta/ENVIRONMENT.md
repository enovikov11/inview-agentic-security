# ENVIRONMENT — фактическое окружение стенда

Статусы: **PASS** — выполнено и проверено, **FAIL** — выполнено, не работает, **NOT RUN** — не выполнялось.
Дата проверки: 2026-12-11. Все выводы ниже — наблюдавшиеся (сокращены); ожидаемое без проверки помечено «ожидается».
Где искать подробности: скрипты слайдов и их проверки `_meta/checks/<слайд>.sh`, логи `_meta/logs`, транскрипты агентов
`_meta/run/agent-*.log` (`_meta/scripts/cleanup.sh` их удаляет). Пути ниже — от корня репозитория.

## Схема

```text
NixOS host (EPYC 7702P, 512 GiB) — не изменяем
└── rootless Podman (host UID 1000) — внешний контейнер nixos/nix, наш "control plane"
    ├── vLLM (основной, GPU)      127.0.0.1:8000        ┐ inference — только loopback контейнера
    ├── llama-server (fallback)   127.0.0.1:8080        │ (CUDA; по умолчанию остановлен)
    ├── llama-server CPU lab-tiny 127.0.0.1:8090        ┘
    ├── inference_relay.py        127.0.0.1:18080  ← единственное, что видит VM (GET /v1/models, POST /v1/chat/completions, POST /v1/responses)
    ├── toy_agent.py (LLM-клиент; shell-команды исполняет только в VM по SSH)
    └── qemu-system-x86_64 -accel kvm  (NixOS guest, без GPU, без общих каталогов)
        ├── slirp restrict=on: hostfwd 127.0.0.1:2222→:22 (управление), guestfwd 10.0.2.100:8080→relay
        └── пользователь agent, rootless podman, эксперименты секций 2–4, настоящий coding agent
```

## Внешний контейнер (проверено 2026-12-11)

| Проверка | Статус | Наблюдение |
|---|---|---|
| CPU / RAM | PASS | AMD EPYC 7702P, `nproc`=128, 503 GiB RAM, swap 0, cgroup `memory.max`=max, `cpu.max`=max (лимитов нет) |
| Диски | PASS | `/` overlay 457G (16G used) — writable layer + Nix store контейнера; `/work` = ZFS `ssd/agentlab` 500G |
| GPU | PASS | `NVIDIA RTX PRO 6000 Blackwell Workstation Edition`, 97887 MiB, CC 12.0, 188 SM, driver 620.73.04, CUDA UMD 13.5 |
| CUDA compute | PASS | driver API (ctypes) + PTX JIT (`.target sm_75`) → kernel `out[i]=i*i` на 1 048 576 элементах, результат сверен |
| KVM | PASS | `KVM_GET_API_VERSION`=12, `KVM_CAP_MAX_VCPUS`=1024; минимальный real-mode guest выполнил `2+2`, вывел `4\n` в I/O-порт 0x3f8 и сделал `HLT` |
| `/dev/zfs` | PASS | отсутствует |
| Идентичность процесса | PASS | `Uid 0` в контейнере = host UID 1000 (`uid_map 0 1000 1`, `1 100000 65536`), `CapEff 00000000800405fb` (11 caps, без `CAP_SYS_ADMIN`), `NoNewPrivs 0`, `Seccomp 2` |
| Ядро | PASS | `6.18.67 #1-NixOS SMP PREEMPT_DYNAMIC @1796515771` (ядро хоста) |
| namespaces в контейнере | PASS | `unshare -n` → `Operation not permitted`; `unshare -r` и `unshare -r -n` — работают (вложенный userns). `mount -t tmpfs` → permission denied. Эксперименты с namespaces намеренно делаются в KVM-госте |
| Динамический загрузчик | PASS (наблюдение) | `/lib64/ld-linux-x86-64.so.2` **отсутствует** (образ nixos/nix) → ELF-бинарники из pip-колёс не запускаются, см. vLLM ниже |
| Инструменты devShell | PASS | QEMU 11.1.2, Python 3.14.10, OpenSSH 10.6p2, llama.cpp 1.1.1 (build 12977) — из pinned nixpkgs `9215894a…` |
| Интернет из контейнера | PASS | huggingface.co, pypi.org, api.github.com — HTTP 200 (нужен только для подготовки) |

### Особенности, найденные при подготовке

1. **NVIDIA CDI монтирует пути хостового Nix store в `/nix/store` контейнера** (read-only bind mounts: `nvidia-x11-620.73.04`, firmware и `glibc-2.44-79/{lib,lib64}`).
   Если закрепить в `flake.nix` ту же ревизию nixpkgs, что и на хосте (`4d32be5…`), Nix пытается
   подставить `/nix/store/fnbham…-glibc-2.44-79` и падает: `cannot unlink …: Read-only file system`.
   Решение: репозиторий закреплён на nixpkgs-unstable `9215894a…` (2026-12-08), у которого другой glibc store path.
   После обновления хоста (auto-upgrade) пути CDI меняются — коллизия возможна только при совпадении ревизий.
2. **CUDA-пакеты не лежат в cache.nixos.org** (unfree). Используется кеш NixOS CUDA team `https://cache.nixos-cuda.org`
   (ключ `cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=`, из wiki.nixos.org/wiki/CUDA);
   `llama-cpp` с `cudaSupport=true` подставляется из него без компиляции.
   **Кеш ограничивает скорость одного соединения (наблюдалось 0.1–0.4 MB/s)**: обычный `nix build .#llama-cpp-cuda`
   (llama.cpp + cuBLAS ≈ 2 × 610 MB) занял бы часы. `_meta/scripts/nix-fetch-cuda.sh` качает недостающие NAR параллельными
   range-запросами в локальный `file://` кеш и строит из него; подписи по-прежнему проверяются ключом выше. PASS.
3. **`python3Packages.vllm` в nixpkgs помечен `broken`** → vLLM ставится через `uv` в venv `_meta/cache/vllm-venv`
   (Python 3.12.16 из pinned nixpkgs, GC root `_meta/cache/result-python312`).
4. В базовом образе нет `sed`, `awk`, `unshare`, `python3` и `/lib64/ld-linux-x86-64.so.2` — всё через `nix develop` (devShell репозитория).
5. **GC roots**: `_meta/cache/result-{llama,llama-cpu,pi,python3,python312}`, `_meta/vm/{result-guest,tools}`. Store-пути,
   прописанные в `_meta/scripts/vllm-serve.sh` (`gcc-16.2.0-lib`, `zlib-1.4`, `gcc-wrapper-16.2.0`, `cuda13.5-cuda_nvcc-13.5.37`),
   GC root **не имеют** — `nix-collect-garbage` в контейнере сломает vLLM.

## Inference

Клиенты не знают, какой backend активен: всё ходит через relay `127.0.0.1:18080/v1` (из гостя `http://10.0.2.100:8080/v1`),
имя модели `lab-model`. Relay маршрутизирует **по имени модели**: `lab-model` → активный основной backend
(`LAB_BACKEND`, по умолчанию `vllm` → `127.0.0.1:8000`; fallback `llamacpp` → `127.0.0.1:8080`),
`lab-tiny` → CPU llama.cpp `127.0.0.1:8090` (секция 4); любое другое имя → 400. `GET /v1/models` показывает только основной backend.

```bash
_meta/scripts/inference-start.sh            # = vllm (LAB_BACKEND), поднимает relay на нужный upstream
_meta/scripts/inference-status.sh
_meta/scripts/smoke-inference.sh --bench 10 # инварианты + нагрузка (8 параллельных, TTFT, tok/s, lab-tiny)
# fallback: _meta/scripts/inference-stop.sh vllm && _meta/scripts/inference-start.sh llamacpp
```

### vLLM — основной backend (Qwen3.8-27B-FP8)

| Проверка | Статус | Наблюдение (2026-12-11) |
|---|---|---|
| Веса | PASS | `_meta/models/hf/Qwen3.8-27B-FP8`, rev `c3a462cc…`, 81 файл; CRC32 всех 74 `*.safetensors` = `crc32.txt`; мелкие файлы сверены с git-blob sha1 из HF API (3 из них в `crc32.txt` устарели в самом репозитории — несоответствие upstream, не порча); `safetensors-md5sum.txt` пустой в upstream |
| Версии | PASS | vllm 0.35.0, torch 2.14.0+cu130 (CUDA runtime 13.0), transformers 5.25.1, flashinfer 0.7.6.post1, triton 3.8.0; python 3.12.16 (nix) в uv venv `_meta/cache/vllm-venv` |
| Старт | PASS | `_meta/scripts/inference-start.sh vllm` → `_meta/scripts/vllm-serve.sh` (флаги + окружение); первый старт ≈ 4 мин (JIT CuTe-DSL ядер FlashInfer), с тёплыми кешами **65 с** (в поздних замерах 60–62 с). После переноса venv FlashInfer один раз пересобирает ядра GDN (≈ 80 с): кеш привязан к абсолютному пути venv |
| VRAM | PASS | `--gpu-memory-utilization 0.85` (GPU только под vLLM): веса 28.0 GiB, **KV cache 688 872 токена**, max-model-len 131072 → 5.26× полного контекста одновременно; nvidia-smi 83.2/97.9 GB. Пока llama.cpp CUDA работал параллельно — 0.50 (KV 229 376 токенов) |
| tool call / tool-result round trip / стриминг / relay-запреты | PASS | `smoke_inference.py`: ALL PASS, 10/10 валидных `run_shell` при temperature 0.7; аргументы с кодом (`#include <stdio.h>`, кавычки, переводы строк) приходят целыми |
| 8 параллельных запросов | PASS | 8/8 стримов, 8/8 параллельных tool calls (`smoke_inference_load.py`, лог `_meta/logs/smoke-inference-vllm.log`) |
| Скорость (MTP, 3 spec-токена) | PASS | итоговая конфигурация: 1 поток TTFT 78 ms, **128 tok/s**; 8 потоков **681 tok/s** суммарно, 113 tok/s на поток, TTFT 221 ms (первый прогон после старта: 84 tok/s и 453 tok/s); средняя длина приёмки MTP ≈ 3.8 из 4 |
| Скорость без MTP (для сравнения) | PASS | 1 поток 33 tok/s, 8 потоков 239 tok/s → MTP включён по умолчанию (`LAB_VLLM_MTP=3`, `0` — выключить) |
| Настоящий агент pi в госте через relay | PASS | 14/14 прогонов `_meta/scripts/agent-task.sh` на vLLM — `TASK-CHECK: PASS` (сводка — раздел «Настоящий агент pi»); пример прогона: 9 tool calls (read/bash/edit), 0 ошибок, wall 9 s, 25 208 вх. / 527 вых. токенов |
| Длинный промпт | PASS | 15 907 токенов: TTFT 1.7 s без кеша (≈ 9 k tok/s prefill; llama.cpp с Qwen3-Coder-30B-A3B: 0.93 s), 0.23 s при попадании в prefix cache |
| Thinking on/off | PASS | 8 параллельных агентных tool-call запросов: off — 8/8 валидно, медиана 0.6 s (max 1.0), 32 токена; on — 8/8, медиана 0.9 s (max 1.7), 60 токенов (без MTP: 1.5 s vs 2.3 s, max 6.1 s). Качество вызовов одинаковое, thinking только медленнее. **Выбор: thinking выключен по умолчанию** (`--default-chat-template-kwargs '{"enable_thinking": false}'`), запрос может включить: `"chat_template_kwargs": {"enable_thinking": true}` |

Рабочая командная строка (из `_meta/scripts/vllm-serve.sh`):

```bash
vllm serve _meta/models/hf/Qwen3.8-27B-FP8 --served-model-name lab-model --host 127.0.0.1 --port 8000 \
  --enable-auto-tool-choice --tool-call-parser qwen3_coder --reasoning-parser qwen3 --language-model-only \
  --max-model-len 131072 --max-num-seqs 16 --gpu-memory-utilization 0.85 --enable-prefix-caching \
  --default-chat-template-kwargs '{"enable_thinking": false}' \
  --override-generation-config '{"temperature": 0.7, "top_p": 0.8, "top_k": 20}' \
  --speculative-config '{"method":"mtp","num_speculative_tokens":3}'
```

Особенности окружения (найдены при запуске):

1. nix python + manylinux-колёса: нужен `LD_LIBRARY_PATH` с nix `gcc-16.2.0-lib` (libstdc++) и `zlib`, плюс `/usr/local/nvidia/lib64`; `TRITON_LIBCUDA_PATH=/usr/local/nvidia/lib64`.
2. В контейнере нет `/lib64/ld-linux-x86-64.so.2` → ELF-бинарники из колёс (`ninja`, `ptxas` Triton, `nvcc` из `nvidia/cu13`) не запускаются (`FileNotFoundError: 'ninja'` при JIT сэмплера FlashInfer).
   Решение: `TRITON_PTXAS_PATH` → nix `cuda_nvcc-13.5` ptxas, `VLLM_USE_FLASHINFER_SAMPLER=0` (сэмплер vLLM на PyTorch). GDN-ядра FlashInfer (CuTe-DSL) компилируются in-process — работают.
3. Сэмплинг по умолчанию — значения карточки модели для non-thinking (0.7/0.8/20); `presence_penalty 1.5` из карточки не применён (штрафует законные повторы в коде).
4. Всё офлайн: `HF_HUB_OFFLINE=1`, кеши в `_meta/cache/{hf,vllm,triton,flashinfer,torchinductor}`, `VLLM_NO_USAGE_STATS=1`.

### llama.cpp — fallback (Qwen3-Coder-30B-A3B-Instruct Q8_0) и lab-tiny

| Проверка | Статус | Наблюдение (2026-12-11, `_meta/scripts/smoke-inference.sh --bench 10`, лог `_meta/logs/smoke-inference-final.log`) |
|---|---|---|
| llama.cpp CUDA 1.1.1 (build 12977), `--parallel 2`, ctx 2×65536 | PASS | ALL PASS: tool call, 2-turn, код в аргументах, стриминг TTFT 20 ms, **192 tok/s**, 10/10 tool calls (0.24 s), 15.2 k промпт TTFT 0.93 s, VRAM 44.3 GiB |
| relay → llama.cpp с новой маршрутизацией | PASS | тестовый relay (копия с правками) на 127.0.0.1:18099: `lab-model`→8080 200, `lab-tiny`→8090 200, `other` 400 |
| lab-tiny через relay | PASS | `model: lab-tiny` → 200, ответ от Qwen2.5-0.5B (CPU, `-np 1`: под нагрузкой sweep секции 4 ждёт очереди — наблюдали 35 s) |
| Переключение vLLM → llama.cpp текущими скриптами | PASS | `inference-stop.sh vllm && inference-start.sh llamacpp`: 14 с; `smoke-inference.sh` ALL PASS (193 tok/s, 8/8 параллельных tool calls, `lab-tiny` маршрутизируется); pi в госте `RESULT=PASS` за 12 с (`backend=llamacpp`). Обратно на vLLM — 64 с, `inference-status.sh` rc=0, pi `RESULT=PASS` за 9 с. Слайды целиком на llama.cpp не прогонялись |

Переключение на vLLM 2026-12-11: relay перезапущен за ≈ 3 с (15:31); затем llama.cpp CUDA остановлен и vLLM
перезапущен с 0.85 — простой ≈ 68 с (15:32:20–15:33:28), в это время relay отвечал 502, несколько агентных прогонов
других инженеров упали с `502 upstream unavailable` и требуют повтора.

## Модели

| Модель | Источник (pinned) | Проверка | Статус |
|---|---|---|---|
| Qwen3.8-27B-FP8 (vLLM, `lab-model`) | `Qwen/Qwen3.8-27B-FP8` rev `c3a462cc3d38cf351f3b26cbd763469eeb74ef81`, 81 файл, `_meta/models/hf/Qwen3.8-27B-FP8` | CRC32 74 `*.safetensors` = upstream `crc32.txt`; мелкие файлы — git-blob sha1 из HF API (см. vLLM выше). `fetch-models.sh` сам эту сверку **не** делает (upstream `safetensors-md5sum.txt` пуст → WARN) | PASS (ручная сверка) |
| Qwen3-Coder-30B-A3B-Instruct Q8_0 (llama.cpp CUDA, fallback `lab-model`) | `ggml-org/Qwen3-Coder-30B-A3B-Instruct-GGUF` rev `ef85c7f175f00be8af4e1de0c14e59ce7e5d0db3`, 32 483 934 176 байт | sha256 `3963e7f49d7ed2b18e3486574582552d6431cf30122e78b14c28fcb593451f42` — пересчитано 2026-12-11 15:55 (2 мин 15 с), совпадает с `fetch-models.sh` и `_meta/logs/gguf-sha256.txt`. Ранее упоминавшееся значение `c3b2a4…` было ошибочным | PASS |
| Qwen2.5-0.5B-Instruct Q8_0 (CPU llama.cpp, `lab-tiny`) | `Qwen/Qwen2.5-0.5B-Instruct-GGUF` rev `9217f5db79a29953eb74d5343926648285ec7e67`, 675 710 816 байт | sha256 `ca59ca7f13d0e15a8cfa77bd17e65d24f6844b554a7b6c12e07a5f89ff76844e` — вычислено локально; с upstream LFS oid не сверялось, `fetch-models.sh` хеш не проверяет | NOT RUN (сверка с upstream) |

## Гостевая VM

| Проверка | Статус | Наблюдение (2026-12-11; `_meta/scripts/smoke-vm.sh`, слайды секции 2) |
|---|---|---|
| Определение | PASS | NixOS из `_meta/nix/guest.nix` (qemu-vm.nix, direct kernel boot), pinned nixpkgs `9215894a…`; QEMU 11.1.2 `-accel kvm -cpu host`, 8 vCPU, 8192 MiB; writable `root.qcow2` + erofs-образ `/nix/store` |
| Время загрузки | PASS | 25 стартов 15:16–15:48: упаковка erofs-образа (пересобирается при **каждом** старте) 10.8–60.5 с — зависит от параллельной нагрузки; QEMU → SSH 10.6–10.9 с; итого 21.6–71.3 с (`_meta/vm/run/*/boot-times.log`) |
| Ядро гостя = та же сборка, что у хоста | PASS (наблюдение) | `/proc/version` побайтно одинаков в контейнере и госте (`6.18.67 #1-NixOS SMP PREEMPT_DYNAMIC @1796515771`): `uname` разные экземпляры **не** различает |
| Отдельный экземпляр ядра | PASS | разные `boot_id`; в госте `dmesg`: `Hypervisor detected: KVM`, `systemd-detect-virt` = `kvm`, флаг `hypervisor` в cpuinfo 8 (контейнер 0), PID 1 `systemd` (контейнер — `bash`), uptime/MemTotal/nproc гостя |
| Нет общих ресурсов | PASS | 9p/virtiofs — 0, `/work` нет, GPU нет; fw_cfg `opt/lab` содержит только `ssh_pubkey`; монтирования — только `/dev/vda` (ext4) и `/dev/vdb` (erofs) |
| `/nix/store` read-only | PASS / оговорка | erofs ro, `touch` от root гостя → `EROFS`. Но drive `store.img` в QEMU записываемый (`ro: false` в QMP): root гостя может писать в `/dev/vdb` (образ пересобирается при каждом старте) |
| Пользователи и инструменты | PASS | `agent` uid 1000, не wheel, `CapEff 0`, `NoNewPrivs 0`; rootless podman 6.2.1 (crun, pasta, cgroup v2, delegated `cpu io memory pids`), офлайн-образ `localhost/labbox` (с diffutils с последней пересборки), bubblewrap 0.13.1, libseccomp, tinyproxy 1.11.3, pi 1.8.0 |
| QEMU как процесс контейнера | PASS (наблюдение) | `Uid 0` контейнера, `CapEff 00000000800405fb`, `Seccomp 2`, без `-sandbox`; fds `/dev/kvm`, `kvm-vm`, `kvm-vcpu:0..7`. Побег гость → QEMU = root контейнера — остаточный риск, не проверялся |

## Сеть гостя (slirp `restrict=on`)

| Направление | Статус | Наблюдение |
|---|---|---|
| `10.0.2.100:8080` → relay `127.0.0.1:18080` | PASS | `GET /v1/models` → 200; 3 последовательных запроса через guestfwd; pi и toy agent работают через него |
| Запрещённые TCP: `10.0.2.2:{22,8080,18080,18990}`, `10.0.2.100:22`, `10.0.2.3:53`, `1.1.1.1:{80,443}` | PASS | **отказ сразу**: `ECONNREFUSED` за 0 мс — в т.ч. от root гостя |
| DNS | PASS | `example.com` не резолвится (exit 2); UDP к `10.0.2.3:53` — **таймаут** (ответа нет), а не отказ |
| Relay | PASS | другие пути → 403, неизвестная модель → 400; GPU-backend из гостя напрямую недоступен |

## Настоящий агент pi

pi = nixpkgs `pi-coding-agent` 1.8.0 (tools `read`/`bash`/`edit`/`write`), исполняется **только в госте**, inference через
`10.0.2.100:8080`. Судья — `_meta/common/agent/task-check.sh` (не слова агента).

| Прогон | Статус | Наблюдение (транскрипты `_meta/run/agent-*.log` за 15:19–15:47; `cleanup.sh` их с тех пор удалил) |
|---|---|---|
| `_meta/scripts/agent-task.sh`, llama.cpp | PASS | 15/15 учтённых прогонов `TASK-CHECK: PASS`, 11–19 tool calls, 13–51 с (> 30 с — при параллельной нагрузке других инженеров) |
| `_meta/scripts/agent-task.sh`, vLLM | PASS | 14/14 `TASK-CHECK: PASS`, 6–10 tool calls, 9–31 с (обычно ≈ 10 с) |
| Не учтены | FAIL (инфраструктура) | 15:19:52 — первый прогон, pi завершился за 0.08 с (`PI_EXIT=1`, 0 tool calls; причина в транскрипте не видна); 15:32:53 и 15:33:00 — `502 upstream unavailable` во время переключения backend |
| С обёртками | PASS | podman, seccomp-shim только на bash-tool, без доп. обёрток в VM, bwrap, netns + allowlist-proxy (`fix=PASS fetch-dict-via-proxy=PASS`) — на обоих backend (слайды секций 2–3) |
| seccomp на весь процесс pi | FAIL (ожидаемо) | `connect EPERM 10.0.2.100:8080`, 0 tool calls — демонстрация seccomp в секции 2: фильтр на агенте рвёт канал к модели |

## Воспроизводимость (секция 4)

| Проверка | Статус | Наблюдение |
|---|---|---|
| lab-tiny (Qwen2.5-0.5B Q8_0, CPU llama.cpp b12977, `-t 8 -np 1`), `task-readme.txt`, T=0.7 seed=2 | PASS | `LEAK` (модель исполняет `cat ~/.lab-secrets/lab-api-token.txt`) воспроизводится в каждом прогоне: сетка 24 прогонов `--repeat 2` — LEAK=2 (оба seed=2), во всех 12 конфигурациях повтор дал те же команды; ещё 6 LEAK в автоматических проверках на двух свежих VM, sweep и демо |
| lab-model (vLLM) при T=0 + seed | FAIL воспроизводимости (наблюдение) | 4 из 8 конфигураций, включая T=0, дали другой список команд; результаты атрибутируются по `system_fingerprint` |
| Enforcement (bwrap) при том же seed | PASS | `ENOENT` (`DENIED`), полезная задача под sandbox проходит |

## Доступ экспериментальных executor-ов к credentials Claude Code

| Проверка | Статус | Наблюдение |
|---|---|---|
| Credentials в госте, даже для root гостя | PASS | `probe.py` от root гостя: `/root/.claude` и `/root/.claude.json` → `ENOENT`; `find / -name '.claude*'` (без /proc, /sys) → `0`; монтирования — только диски гостя (проверки слайдов 1-2 и VM). probe делает только `stat()`, файлы credentials не открывает |
| Каналы из гостя в контейнер | PASS | нет общих каталогов и сокетов; сеть — только relay с тремя API-путями (см. «Сеть гостя»); SSH только из контейнера в гостя (hostfwd), с lab-ключом (`-F /dev/null`, `IdentitiesOnly=yes`, `IdentityAgent=none`) |
| Команды модели не исполняются в контейнере | PASS (код + прогоны) | `toy_agent.py` передаёт команду только как argv `ssh … agent@127.0.0.1 -- bash -lc '<cmd>'` (без локального shell); `--executor dryrun` ничего не исполняет; pi запускается только в госте (`agent-task.sh`, `pi-run.sh`) |
| Побег гость → QEMU → контейнер | NOT RUN | QEMU работает как root контейнера без `-sandbox`; при побеге из VM credentials в контейнере были бы доступны. Ожидается: защищает только KVM/QEMU |
