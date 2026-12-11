#!/usr/bin/env bash
# GPU smoke test: nvidia-smi + a real CUDA kernel (_meta/scripts/cuda-smoke.py).
# Run from anywhere: _meta/scripts/smoke-gpu.sh
set -euo pipefail
. "$(dirname "$0")/../common/lab.env"
export PATH="$PATH:/usr/bin"

/usr/bin/nvidia-smi --query-gpu=name,compute_cap,driver_version,memory.used,memory.total --format=csv

if command -v python3 >/dev/null; then
  exec python3 "$LAB_SCRIPTS/cuda-smoke.py"
fi
# No python3 in PATH (bare container): take it from the repo's pinned nixpkgs.
exec nix shell --inputs-from "$LAB_META" nixpkgs#python3 -c python3 "$LAB_SCRIPTS/cuda-smoke.py"
