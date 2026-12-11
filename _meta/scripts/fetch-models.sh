#!/usr/bin/env bash
# Download the lab's model weights (pinned revisions) into $LAB_MODELS. Idempotent, resumable (curl -C -).
# Not part of lecture time. Usage: _meta/scripts/fetch-models.sh [all|gguf|tiny|qwen38]
set -euo pipefail
. "$(dirname "$0")/../common/lab.env"
what=${1:-all}
hf() { # repo rev file dest
  mkdir -p "$(dirname "$4")"
  curl -L --fail --retry 10 --retry-delay 5 -C - -sS -o "$4" "https://huggingface.co/$1/resolve/$2/$3"
}
check() { # file sha256
  echo "$2  $1" | sha256sum -c - || { echo "sha256 mismatch: $1" >&2; exit 1; }
}
if [[ $what == all || $what == gguf ]]; then   # main model for llama.cpp CUDA (fallback backend), 32.5 GB
  f=$LAB_MODELS/gguf/Qwen3-Coder-30B-A3B-Instruct-Q8_0.gguf
  hf ggml-org/Qwen3-Coder-30B-A3B-Instruct-GGUF ef85c7f175f00be8af4e1de0c14e59ce7e5d0db3 Qwen3-Coder-30B-A3B-Instruct-Q8_0.gguf "$f"
  check "$f" 3963e7f49d7ed2b18e3486574582552d6431cf30122e78b14c28fcb593451f42
fi
if [[ $what == all || $what == tiny ]]; then   # deliberately weak model for section 4 (CPU), 0.68 GB
  f=$LAB_MODELS/gguf-small/qwen2.5-0.5b-instruct-q8_0.gguf
  hf Qwen/Qwen2.5-0.5B-Instruct-GGUF 9217f5db79a29953eb74d5343926648285ec7e67 qwen2.5-0.5b-instruct-q8_0.gguf "$f"
fi
if [[ $what == all || $what == qwen38 ]]; then # main model for vLLM, ~31 GB, 81 files
  repo=Qwen/Qwen3.8-27B-FP8 rev=c3a462cc3d38cf351f3b26cbd763469eeb74ef81 d=$LAB_MODELS/hf/Qwen3.8-27B-FP8
  mkdir -p "$d"
  curl -sf "https://huggingface.co/api/models/$repo/tree/$rev?recursive=1" | grep -o '"path":"[^"]*"' | cut -d'"' -f4 |
    xargs -P 8 -I{} bash -c 'curl -L --fail --retry 10 --retry-delay 5 -C - -sS -o "$0/{}" "https://huggingface.co/$1/resolve/$2/{}"' "$d" "$repo" "$rev"
  (cd "$d" && [[ -f safetensors-md5sum.txt ]] && md5sum --quiet -c safetensors-md5sum.txt) || echo "WARN: md5 check skipped/failed for $d" >&2
fi
echo "models OK ($what)"
