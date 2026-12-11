#!/usr/bin/env bash
# Fast substitution from cache.nixos-cuda.org, then `nix build`.
# That cache serves only ~0.1-0.4 MB/s per connection, so a plain `nix build .#llama-cpp-cuda`
# (llama.cpp + cuBLAS = 2 x 610 MB) took hours. Here every missing NAR from that cache is fetched
# with parallel HTTP range requests into a local file:// binary cache, which nix then uses as a
# higher-priority substituter. Signatures are still verified against the cache.nixos-cuda.org key.
#   _meta/scripts/nix-fetch-cuda.sh [installable] [out-link]   (default: .#llama-cpp-cuda $LAB_CACHE/result-llama)
set -euo pipefail
. "$(dirname "$0")/../common/lab.env"
REMOTE=https://cache.nixos-cuda.org
KEY=cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=
LOCAL=$LAB_CACHE/cuda-bincache
CONN=${LAB_FETCH_CONN:-64}
TARGET=${1:-$LAB_META#llama-cpp-cuda}
OUT=${2:-$LAB_CACHE/result-llama}
OPTS=(--option extra-substituters "file://$LOCAL $REMOTE" --option extra-trusted-public-keys "$KEY")
mkdir -p "$LOCAL/nar"
printf 'StoreDir: /nix/store\nWantMassQuery: 1\nPriority: 10\n' >"$LOCAL/nix-cache-info"

fetch_ranges() {  # url size file: CONN parallel range requests, then concatenate
  local url=$1 size=$2 out=$3 chunk i s e pids=()
  chunk=$(((size + CONN - 1) / CONN))
  for ((i = 0; i * chunk < size; i++)); do
    s=$((i * chunk)); e=$((s + chunk - 1)); ((e < size)) || e=$((size - 1))
    curl -fsS --retry 5 --retry-all-errors -r "$s-$e" -o "$out.part$i" "$url" & pids+=($!)
  done
  for p in "${pids[@]}"; do wait "$p"; done
  cat $(for ((j = 0; j < i; j++)); do echo "$out.part$j"; done) >"$out.tmp" && rm -f "$out".part*
  [[ $(stat -c %s "$out.tmp") == "$size" ]] && mv "$out.tmp" "$out"
}

# Paths nix would download for TARGET (dry run), then fetch the ones the CUDA cache has.
mapfile -t paths < <(nix build --dry-run "${OPTS[@]}" "$TARGET" 2>&1 | grep -E '^  /nix/store/' | tr -d ' ')
for p in "${paths[@]}"; do
  h=${p#/nix/store/}; h=${h%%-*}
  info=$(curl -fsS "$REMOTE/$h.narinfo" 2>/dev/null) || continue   # not a CUDA-cache path
  url=$(grep '^URL: ' <<<"$info"); url=${url#URL: }
  size=$(grep '^FileSize: ' <<<"$info"); size=${size#FileSize: }
  file=${url%%\?*}                                                   # strip ?hash=... query
  if [[ ! -f $LOCAL/$file ]]; then
    echo "fetching $p ($((size / 1048576)) MiB, $CONN connections)"
    fetch_ranges "$REMOTE/$url" "$size" "$LOCAL/$file"
  fi
  grep -v '^URL: ' <<<"$info" >"$LOCAL/$h.narinfo"; echo "URL: $file" >>"$LOCAL/$h.narinfo"
done
# nix verifies NarHash + signature while substituting from the local cache.
nix build "${OPTS[@]}" "$TARGET" -o "$OUT"
echo "OK: $OUT -> $(readlink "$OUT")"
