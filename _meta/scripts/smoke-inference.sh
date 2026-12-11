#!/usr/bin/env bash
# Inference invariants through the relay: models, chat, tool calls, 2-turn, 5 sequential,
# streaming, relay denials; prints TTFT, tok/s, VRAM.  Needs _meta/scripts/inference-start.sh first.
#   _meta/scripts/smoke-inference.sh [--bench N]
# Then load/latency (smoke_inference_load.py): 8 concurrent streams + 8 concurrent tool calls,
# TTFT, tok/s single and aggregate, relay routing of "lab-tiny". LAB_SMOKE_LOAD=0 skips it.
set -euo pipefail
. "$(dirname "$0")/../common/lab.env"
export PATH="$PATH:/usr/bin"

PY=$(command -v python3 || true)
if [[ -z $PY ]]; then
  nix build --inputs-from "$LAB_META" nixpkgs#python3 -o "$LAB_CACHE/result-python3" 2>/dev/null
  PY=$LAB_CACHE/result-python3/bin/python3
fi
echo "backend: $(cat "$LAB_RUN/backend" 2>/dev/null || echo '?')"
rc=0
"$PY" "$LAB_SCRIPTS/smoke_inference.py" --api "$LAB_API" "$@" || rc=$?
if [[ ${LAB_SMOKE_LOAD:-1} == 1 ]]; then
  echo; echo "-- load: concurrency ${LAB_SMOKE_CONCURRENCY:-8} --"
  "$PY" "$LAB_SCRIPTS/smoke_inference_load.py" --api "$LAB_API" --concurrency "${LAB_SMOKE_CONCURRENCY:-8}" --tiny || rc=$?
fi
echo "VRAM used/total: $(/usr/bin/nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader)"
exit $rc
