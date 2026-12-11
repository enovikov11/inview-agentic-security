#!/usr/bin/env bash
# Start the inference backend (GPU, outer container, 127.0.0.1 only) and the filtering relay.
#   _meta/scripts/inference-start.sh [llamacpp|vllm]      (default: $LAB_BACKEND)
# Idempotent: an already running healthy service is left alone.
set -euo pipefail
. "$(dirname "$0")/svc-lib.sh"   # lab.env + svc_alive/svc_pid (pid file AND command line must match)
export PATH="$PATH:/usr/bin"
BACKEND=${1:-$LAB_BACKEND}
mkdir -p "$LAB_RUN" "$LAB_CACHE"

# llama.cpp tuning (see ENVIRONMENT.md for the measurements behind these defaults)
: "${LAB_LLAMA_SERVER:=$LAB_CACHE/result-llama/bin/llama-server}"
: "${LAB_LLAMA_CTX:=131072}"        # total KV cache; split evenly across slots
: "${LAB_LLAMA_PARALLEL:=2}"        # 2 slots x 65536 tokens each
: "${LAB_LLAMA_UBATCH:=2048}"       # bigger physical batch -> faster prompt processing
: "${LAB_START_TIMEOUT:=600}"       # seconds to wait for model load

http_ok() { curl -fsS -m 5 -o /dev/null "$1" 2>/dev/null; }

# Start "$@" detached in its own session, clean environment, log + pid file in $LAB_RUN.
start_bg() {
  local name=$1; shift
  local -a cmd=(env -i PATH=/usr/bin:/bin HOME="$LAB_RUN" LANG=C.UTF-8 "$@")
  if command -v setsid >/dev/null; then cmd=(setsid "${cmd[@]}"); fi
  nohup "${cmd[@]}" >>"$LAB_RUN/$name.log" 2>&1 </dev/null &
  echo $! >"$LAB_RUN/$name.pid"
  echo "started $name pid $(cat "$LAB_RUN/$name.pid"), log $LAB_RUN/$name.log"
}

wait_ready() {  # name url timeout
  local name=$1 url=$2 deadline=$((SECONDS + $3))
  printf 'waiting for %s (%s) ' "$name" "$url"
  until http_ok "$url"; do
    if ! svc_alive "$name"; then
      echo; echo "ERROR: $name exited during startup; last log lines:" >&2
      tail -n 25 "$LAB_RUN/$name.log" >&2; exit 1
    fi
    if ((SECONDS > deadline)); then echo; echo "ERROR: $name not ready after $3 s" >&2; exit 1; fi
    printf .; sleep 2
  done
  echo " ready after ${SECONDS}s"
}

refuse_other() {  # only one heavy backend at a time (VRAM); LAB_ALLOW_BOTH=1 for a hand-over
  if [[ ${LAB_ALLOW_BOTH:-0} != 1 ]] && svc_alive "$1"; then
    echo "ERROR: $1 is running; stop it first: _meta/scripts/inference-stop.sh $1" >&2; exit 1
  fi
}

case $BACKEND in
  llamacpp)
    refuse_other vllm
    PORT=$LAB_LLAMACPP_PORT
    if svc_alive llamacpp; then
      echo "llama-server already running (pid $(cat "$LAB_RUN/llamacpp.pid"))"
    else
      [[ -x $LAB_LLAMA_SERVER ]] || { echo "ERROR: $LAB_LLAMA_SERVER missing. Build it:
  nix build $LAB_META#llama-cpp-cuda -o $LAB_CACHE/result-llama \\
    --option extra-substituters https://cache.nixos-cuda.org \\
    --option extra-trusted-public-keys cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=" >&2; exit 1; }
      [[ -f $LAB_GGUF ]] || { echo "ERROR: model $LAB_GGUF missing" >&2; exit 1; }
      # --jinja: model's own chat template -> native tool-call parsing (OpenAI tool_calls).
      # Built-in server tools / MCP proxy / web UI stay disabled (defaults + --no-webui).
      start_bg llamacpp LLAMA_CACHE="$LAB_CACHE/llama.cpp" "$LAB_LLAMA_SERVER" \
        --model "$LAB_GGUF" --alias "$LAB_MODEL_NAME" \
        --host 127.0.0.1 --port "$PORT" \
        --jinja --n-gpu-layers all --flash-attn on \
        --ctx-size "$LAB_LLAMA_CTX" --parallel "$LAB_LLAMA_PARALLEL" --no-kv-unified \
        --ubatch-size "$LAB_LLAMA_UBATCH" --no-webui
    fi
    wait_ready llamacpp "http://127.0.0.1:$PORT/health" "$LAB_START_TIMEOUT"
    ;;
  vllm)
    refuse_other llamacpp
    PORT=$LAB_VLLM_PORT
    : "${LAB_VLLM_VENV:=$LAB_CACHE/vllm-venv}"
    if [[ ! -x $LAB_VLLM_VENV/bin/vllm ]]; then
      echo "ERROR: vLLM not yet installed ($LAB_VLLM_VENV/bin/vllm missing)" >&2; exit 1
    fi
    if svc_alive vllm; then
      echo "vLLM already running (pid $(cat "$LAB_RUN/vllm.pid"))"
    else
      # _meta/scripts/vllm-serve.sh holds the flags + environment (nix libs, offline caches); pass tunables through env -i
      vars=()
      for v in LAB_VLLM_GPU_UTIL LAB_VLLM_MAX_LEN LAB_VLLM_MAX_SEQS LAB_VLLM_THINKING LAB_VLLM_MTP LAB_VLLM_SAMPLING LAB_VLLM_EXTRA; do
        [[ -n ${!v:-} ]] && vars+=("$v=${!v}")
      done
      start_bg vllm "${vars[@]}" "$BASH" "$LAB_SCRIPTS/vllm-serve.sh"
    fi
    wait_ready vllm "http://127.0.0.1:$PORT/health" "$LAB_START_TIMEOUT"   # cold start ~3-5 min
    ;;
  *) echo "usage: $0 [llamacpp|vllm]" >&2; exit 2 ;;
esac
echo "$BACKEND" >"$LAB_RUN/backend"

# --- filtering relay: the only endpoint agents / the guest VM may use ---
PY=$(command -v python3 || true)
if [[ -z $PY ]]; then  # bare container: pinned python3 from the repo's nixpkgs (GC-rooted)
  nix build --inputs-from "$LAB_META" nixpkgs#python3 -o "$LAB_CACHE/result-python3" 2>/dev/null
  PY=$LAB_CACHE/result-python3/bin/python3
fi
if svc_alive relay && [[ $(cat "$LAB_RUN/relay.upstream" 2>/dev/null) == "$PORT" ]]; then
  echo "relay already running (pid $(cat "$LAB_RUN/relay.pid"))"
else
  "$(dirname "$0")/inference-stop.sh" relay >/dev/null
  start_bg relay LAB_MODEL_NAME="$LAB_MODEL_NAME" "$PY" "$LAB_COMMON/inference_relay.py" \
    --listen "127.0.0.1:$LAB_RELAY_PORT" --upstream "http://127.0.0.1:$PORT" --log "$LAB_RUN/relay.log"
  echo "$PORT" >"$LAB_RUN/relay.upstream"
fi
wait_ready relay "http://127.0.0.1:$LAB_RELAY_PORT/v1/models" 30
echo "OK: $BACKEND on 127.0.0.1:$PORT, relay $LAB_API (model $LAB_MODEL_NAME)"
