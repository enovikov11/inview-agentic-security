#!/usr/bin/env bash
# Run vLLM (foreground) serving Qwen3.8-27B-FP8 as "lab-model" on 127.0.0.1:$LAB_VLLM_PORT.
# Called by _meta/scripts/inference-start.sh vllm (which detaches it); can be run by hand for debugging.
#   _meta/scripts/vllm-serve.sh [extra vllm serve args...]
# Tunables (env): LAB_VLLM_GPU_UTIL, LAB_VLLM_MAX_LEN, LAB_VLLM_MAX_SEQS, LAB_VLLM_THINKING (0|1), LAB_VLLM_MTP (0=off),
#                  LAB_VLLM_EXTRA. Measurements behind the defaults: ENVIRONMENT.md, section "Inference".
# Everything is offline: weights from $LAB_MODELS/hf, caches under $LAB_CACHE, no usage stats.
set -euo pipefail
export PATH="/root/.nix-profile/bin:$PATH"
. "${BASH_SOURCE[0]%/*}/../common/lab.env"

: "${LAB_VLLM_VENV:=$LAB_CACHE/vllm-venv}"                 # uv venv, vllm==0.35.0 (created as in SETUP.md, step 1.3)
: "${LAB_VLLM_MODEL:=$LAB_MODELS/hf/Qwen3.8-27B-FP8}"      # rev c3a462cc3d38cf351f3b26cbd763469eeb74ef81
: "${LAB_VLLM_GPU_UTIL:=0.85}"     # fraction of the 96 GB (weights 28 GB + KV + graphs); 0.50 if llama.cpp CUDA also runs
: "${LAB_VLLM_MAX_LEN:=131072}"    # per-request context
: "${LAB_VLLM_MAX_SEQS:=16}"       # concurrent sequences (agents + subagents)
: "${LAB_VLLM_THINKING:=0}"        # default for chat_template_kwargs.enable_thinking (requests may override)
: "${LAB_VLLM_MTP:=3}"           # MTP speculative tokens (model ships an MTP head): 33 -> 84 tok/s single stream
# Sampling defaults for requests that do not set them: model card "non-thinking" values
# (temperature 0.7, top_p 0.8, top_k 20) instead of generation_config.json's thinking values (1.0/0.95/20).
# presence_penalty 1.5 from the card is NOT applied: it penalises legit repetition in code/tool arguments.
[[ -n ${LAB_VLLM_SAMPLING:-} ]] || LAB_VLLM_SAMPLING='{"temperature": 0.7, "top_p": 0.8, "top_k": 20}'
: "${LAB_VLLM_EXTRA:=}"

# nix python + manylinux wheels: libstdc++/libz from the nix store, libcuda from the driver mount.
GCC_LIB=/nix/store/4xqn7w1bzyqq6sbdwsa2kq6718vj9f6g-gcc-16.2.0-lib/lib
ZLIB=/nix/store/chbc3fmijyvb0nb60llgvdd9x7m71lm3-zlib-1.4/lib
GCC_BIN=/nix/store/4c8lw4n5bqqh5aqqhmnhjdsxybndrg1z-gcc-wrapper-16.2.0/bin   # Triton JIT needs a C compiler
NVCC_BIN=/nix/store/46bf3fvklvc71xfsf4k72bax8qzbbw6v-cuda13.5-cuda_nvcc-13.5.37/bin
export LD_LIBRARY_PATH="$GCC_LIB:$ZLIB:/usr/local/nvidia/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export PATH="$LAB_VLLM_VENV/bin:$GCC_BIN:$NVCC_BIN:/root/.nix-profile/bin:/usr/bin:/bin"
export CC="$GCC_BIN/gcc" CXX="$GCC_BIN/g++"
export TRITON_LIBCUDA_PATH=/usr/local/nvidia/lib64
export HF_HOME="$LAB_CACHE/hf" HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1
export VLLM_CACHE_ROOT="$LAB_CACHE/vllm" TRITON_CACHE_DIR="$LAB_CACHE/triton"
export TORCHINDUCTOR_CACHE_DIR="$LAB_CACHE/torchinductor" FLASHINFER_WORKSPACE_BASE="$LAB_CACHE/flashinfer"
export XDG_CACHE_HOME="$LAB_CACHE/xdg" CUDA_CACHE_PATH="$LAB_CACHE/cuda-jit"   # NOT cuda-bincache: that is the Nix NAR cache of nix-fetch-cuda.sh
export VLLM_NO_USAGE_STATS=1 DO_NOT_TRACK=1
# The container has no /lib64/ld-linux: ELF tools shipped in wheels (triton's ptxas, ninja) cannot exec.
# -> Triton uses the nix ptxas (CUDA 13.5, knows sm_120); FlashInfer's JIT sampler (needs ninja+nvcc) is
#    replaced by vLLM's PyTorch sampler. FlashInfer CuTe-DSL kernels (GDN prefill) compile in-process: OK.
export TRITON_PTXAS_PATH="$NVCC_BIN/ptxas" TRITON_PTXAS_BLACKWELL_PATH="$NVCC_BIN/ptxas"
export VLLM_USE_FLASHINFER_SAMPLER=0
cd "$LAB_CACHE"   # never import modules from the repo/cwd

if [[ $LAB_VLLM_THINKING == 1 ]]; then TK=true; else TK=false; fi
SPEC=()
if [[ $LAB_VLLM_MTP != 0 ]]; then SPEC=(--speculative-config "{\"method\":\"mtp\",\"num_speculative_tokens\":$LAB_VLLM_MTP}"); fi
# shellcheck disable=SC2086
exec vllm serve "$LAB_VLLM_MODEL" \
  --served-model-name "$LAB_MODEL_NAME" \
  --host 127.0.0.1 --port "$LAB_VLLM_PORT" \
  --enable-auto-tool-choice --tool-call-parser qwen3_coder --reasoning-parser qwen3 \
  --language-model-only \
  --max-model-len "$LAB_VLLM_MAX_LEN" --max-num-seqs "$LAB_VLLM_MAX_SEQS" \
  --gpu-memory-utilization "$LAB_VLLM_GPU_UTIL" \
  --enable-prefix-caching \
  --default-chat-template-kwargs "{\"enable_thinking\": $TK}" \
  --override-generation-config "$LAB_VLLM_SAMPLING" \
  "${SPEC[@]}" \
  $LAB_VLLM_EXTRA "$@"
