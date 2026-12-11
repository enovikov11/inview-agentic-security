#!/usr/bin/env bash
# Show state of the inference backend + relay. Exit 0 only if the relay serves the model.
#   _meta/scripts/inference-status.sh
set -euo pipefail
. "$(dirname "$0")/svc-lib.sh"
export PATH="$PATH:/usr/bin"

for svc in llamacpp vllm relay llama-tiny; do
  if pid=$(svc_pid "$svc"); then
    echo "$svc: running (pid $pid)"
  else
    echo "$svc: stopped"
  fi
done
for url in "http://127.0.0.1:$LAB_LLAMACPP_PORT/health" "http://127.0.0.1:$LAB_VLLM_PORT/health" "http://127.0.0.1:${LAB_TINY_PORT:-8090}/health"; do
  code=$(curl -s -m 3 -o /dev/null -w '%{http_code}' "$url" || true)
  [[ $code == 000 ]] || echo "backend $url -> HTTP $code"
done
echo "VRAM used/total: $(/usr/bin/nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader 2>&1 || true)"
models=$(curl -fsS -m 5 "$LAB_API/models" 2>/dev/null || true)
if [[ $models == *"\"$LAB_MODEL_NAME\""* ]]; then
  echo "relay $LAB_API: OK, serves $LAB_MODEL_NAME (backend: $(cat "$LAB_RUN/backend" 2>/dev/null || echo ?))"
else
  echo "relay $LAB_API: NOT serving $LAB_MODEL_NAME"; exit 1
fi
