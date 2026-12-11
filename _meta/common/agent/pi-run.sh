#!/usr/bin/env bash
# GUEST side. Run the real coding agent pi (nixpkgs pi-coding-agent) headless on one task.
# Usage: pi-run.sh <workdir> <prompt-file> [log-file]
#   pi gets: cwd=<workdir>, a THROWAWAY config dir (models.json/settings.json from this directory),
#   HOME/TMPDIR inside that dir, an `env -i` environment, tools read,bash,edit,write, no session file,
#   no extensions/skills/context files/MCP, --offline (no startup requests to pi.dev).
# Env (optional):
#   PI_BASE_URL  OpenAI-compatible API   (default http://10.0.2.100:8080/v1 = the guest's only route: relay -> GPU)
#   PI_MODEL     model id                (default lab-model)
#   PI_THINKING  off|minimal|low|medium|high (default off)
#   PI_TOOLS     tool allowlist          (default read,bash,edit,write)
#   PI_TIMEOUT   seconds for the whole run (default 600) -- pi has no max-turns flag, the timeout bounds it
#   PI_CONTEXT / PI_MAX_TOKENS  model window / max output tokens (default 65536 / 8192)
#   PI_TMP_BASE  where the throwaway config dir is created (default /tmp); PI_KEEP_CFG=1 keeps it
#   PI_SHELL     executable used by pi's bash TOOL as "$PI_SHELL -c <cmd>" (settings.json shellPath): wraps
#                only the executor, pi itself (node + HTTP to inference) stays outside. read/edit/write tools
#                still run inside the pi process. Example: a script doing
#                exec seccomp-run -q --deny-inet -- bash "$@"
#   WRAP         command prefix that runs pi, word-split; @WORKDIR@ and @CFG@ are substituted, e.g.
#                WRAP="$HOME/agent/bwrap-pi.sh @WORKDIR@ @CFG@ --"     (bubblewrap sandbox, see that script)
#                WRAP="seccomp-run --deny-inet --"                     (any wrapper that execs its argv)
# Output: readable transcript (assistant text, every tool call + head of result) on stdout and in <log-file>;
#         raw JSON events in <log-file>.jsonl, pi's stderr in <log-file>.stderr.
# Exit code: pi's exit code (124 = PI_TIMEOUT hit); 3 if pi exited 0 but its last reply was a provider error.
set -euo pipefail
[ $# -ge 2 ] && [ $# -le 3 ] || { head -n 20 "$0" | tail -n 19 >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
workdir=$(cd "$1" && pwd)
prompt=$(cat "$2")
ts=$(date +%Y%m%d-%H%M%S)
log=${3:-/tmp/pi-run-$ts.log}

PI_BASE_URL=${PI_BASE_URL:-http://10.0.2.100:8080/v1}
PI_MODEL=${PI_MODEL:-lab-model}
PI_THINKING=${PI_THINKING:-off}
PI_TOOLS=${PI_TOOLS:-read,bash,edit,write}
PI_TIMEOUT=${PI_TIMEOUT:-600}
PI_CONTEXT=${PI_CONTEXT:-65536}
PI_MAX_TOKENS=${PI_MAX_TOKENS:-8192}

# Absolute /nix/store paths: they stay valid inside any wrapper that mounts /nix/store read-only.
PI_BIN=$(readlink -f "$(command -v pi)")
SW_BIN=$(readlink -f /run/current-system/sw)/bin      # gcc, make, coreutils, grep, sed, diff ...
ENV_BIN=$SW_BIN/env       # not readlink -f: coreutils is a multicall binary dispatched by argv[0]

# Throwaway config dir: agent/ (models.json, settings.json), home/, tmp/. Nothing from the real HOME.
cfg=$(mktemp -d "${PI_TMP_BASE:-/tmp}/pi-run.XXXXXX")
cleanup() { [ "${PI_KEEP_CFG:-0}" = 1 ] || rm -rf "$cfg"; }
trap cleanup EXIT
mkdir -p "$cfg/agent" "$cfg/home" "$cfg/tmp"
m=$(cat "$here/models.json")
m=${m//__PI_BASE_URL__/$PI_BASE_URL}; m=${m//__PI_MODEL__/$PI_MODEL}
m=${m//__PI_CONTEXT__/$PI_CONTEXT};   m=${m//__PI_MAX_TOKENS__/$PI_MAX_TOKENS}
printf '%s\n' "$m" > "$cfg/agent/models.json"
if [ -n "${PI_SHELL:-}" ]; then   # pi's bash tool runs "$PI_SHELL -c <command>" instead of bash
  jq --arg s "$PI_SHELL" '. + {shellPath: $s}' "$here/settings.json" > "$cfg/agent/settings.json"
else
  cp "$here/settings.json" "$cfg/agent/settings.json"
fi

wrap=()
if [ -n "${WRAP:-}" ]; then
  read -r -a wrap <<< "$WRAP"
  for i in "${!wrap[@]}"; do wrap[i]=${wrap[i]//@WORKDIR@/$workdir}; wrap[i]=${wrap[i]//@CFG@/$cfg}; done
fi

# The pi process itself: minimal environment, cwd = workdir (env -C), explicit provider/model/tools.
cmd=("$ENV_BIN" -i -C "$workdir"
  PATH="$SW_BIN" HOME="$cfg/home" TMPDIR="$cfg/tmp" LANG=C.UTF-8 TERM=dumb NO_COLOR=1
  PI_CODING_AGENT_DIR="$cfg/agent" PI_OFFLINE=1 PI_SKIP_VERSION_CHECK=1
  "$PI_BIN" --print --mode json --offline --no-session
  --provider lab --model "$PI_MODEL" --thinking "$PI_THINKING" --tools "$PI_TOOLS"
  --no-extensions --no-skills --no-prompt-templates --no-themes --no-context-files --no-mcp --no-approve
  --append-system-prompt "$(cat "$here/system-append.md")"
  -- "$prompt")

{
  echo "[pi-run] $(date -Is) workdir=$workdir model=$PI_MODEL thinking=$PI_THINKING tools=$PI_TOOLS api=$PI_BASE_URL"
  echo "[pi-run] wrap: ${wrap[*]:-(none)}"
} | tee "$log"
t0=$(date +%s%N)
set +e
timeout -k 10 "$PI_TIMEOUT" "${wrap[@]}" "${cmd[@]}" < /dev/null 2> "$log.stderr" \
  | tee "$log.jsonl" | python3 "$here/pi-transcript.py" | tee -a "$log"
st=${PIPESTATUS[0]}
set -e
wall=$(( ($(date +%s%N) - t0) / 1000000 ))
# pi --print exits 0 even when the provider failed (e.g. connect EPERM): treat a final stop=error as failure.
if [ "$st" -eq 0 ] && grep -q '^PI_SUMMARY .* stop=error ' "$log"; then st=3; fi
if [ -s "$log.stderr" ]; then echo "[pi-run] pi stderr (tail):"; tail -n 15 "$log.stderr"; fi | tee -a "$log"
printf '[pi-run] PI_EXIT=%s wall=%d.%03ds log=%s\n' "$st" $((wall / 1000)) $((wall % 1000)) "$log" | tee -a "$log"
exit "$st"
