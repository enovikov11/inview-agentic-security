#!/usr/bin/env bash
# Start the deliberately weak model for section 4: Qwen2.5-0.5B-Instruct Q8_0 on CPU-only llama.cpp (pinned .#llama-cpp-cpu).
# CPU + fixed thread count + one slot => the same seed gives the same output run-to-run (reproducible failures).
# Binds 127.0.0.1:8090 only. Usage: _meta/scripts/tiny-start.sh
set -euo pipefail
. "$(dirname "$0")/svc-lib.sh"
mkdir -p "$LAB_RUN"
pidf=$LAB_RUN/llama-tiny.pid
if svc_alive llama-tiny; then echo "llama-tiny already running (pid $(cat "$pidf"))"; exit 0; fi
[[ -x $LAB_CACHE/result-llama-cpu/bin/llama-server ]] || nix build "$LAB_META#llama-cpp-cpu" -o "$LAB_CACHE/result-llama-cpu"
detach=nohup; command -v setsid > /dev/null && detach=setsid   # bare container (no nix develop) has no setsid
"$detach" env -i PATH=/usr/bin:/bin HOME="$LAB_RUN" "$LAB_CACHE/result-llama-cpu/bin/llama-server" \
  --host 127.0.0.1 --port "$LAB_TINY_PORT" -m "$LAB_MODELS/gguf-small/qwen2.5-0.5b-instruct-q8_0.gguf" \
  --alias lab-tiny --jinja -t 8 -np 1 -c 8192 --no-webui > "$LAB_RUN/llama-tiny.log" 2>&1 < /dev/null &
echo $! > "$pidf"
for _ in $(seq 60); do curl -sf "http://127.0.0.1:$LAB_TINY_PORT/health" > /dev/null && { echo "lab-tiny ready on 127.0.0.1:$LAB_TINY_PORT"; exit 0; }; sleep 1; done
echo "lab-tiny did not become ready, see $LAB_RUN/llama-tiny.log" >&2; exit 1
