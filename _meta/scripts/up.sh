#!/usr/bin/env bash
# Bring the whole lecture stand up and prove it works, in one command. Run it inside the stand's container,
# from any directory; nix develop is entered automatically. Idempotent: services that already run are kept.
#   _meta/scripts/up.sh             vLLM "lab-model" + relay, CPU "lab-tiny", FRESH guest "lab" with fixtures
#   _meta/scripts/up.sh --keep-vm   same, but keep the guest as it is (it is only booted if it is down)
# Last line: "STAND READY …" (exit 0) or "STAND NOT READY …" (exit 1). Cold start after cleanup.sh: ~1.5-2 min.
# Backend: LAB_BACKEND=llamacpp selects the llama.cpp fallback (stop vLLM first, see _meta/SETUP.md).
set -euo pipefail
META=$(cd "$(dirname "$0")/.." && pwd)
if [[ -z ${LAB_DEVSHELL:-} && -z ${_LAB_UP_REEXEC:-} ]]; then   # services need setsid & co. from the devShell
  export LAB_META=$META _LAB_UP_REEXEC=1 PATH="$PATH:/usr/bin"
  exec nix develop "$META" --accept-flake-config --option warn-dirty false --quiet --command bash "$0" "$@"
fi
. "$META/common/lab.env"
export PATH="$PATH:/usr/bin"
case ${1:-} in
  "") keep_vm=0 ;;
  --keep-vm) keep_vm=1 ;;
  *) echo "usage: $0 [--keep-vm]" >&2; exit 2 ;;
esac

hdr() { printf '\n== %s\n' "$*"; }
hdr "1/3 inference: $LAB_BACKEND + relay $LAB_API"
"$LAB_SCRIPTS/inference-start.sh"
hdr "2/3 lab-tiny (CPU, section 4)"
"$LAB_SCRIPTS/tiny-start.sh"
if ((keep_vm)); then
  hdr "3/3 guest $LAB_VM_NAME (kept as is)"
  "$LAB_SCRIPTS/vm-start.sh"
else
  hdr "3/3 fresh guest $LAB_VM_NAME + fixtures"
  "$LAB_SCRIPTS/reset.sh"
fi

hdr "check: real requests along the paths the slides use"
fails=0
check() {  # label command...
  local label=$1 out; shift
  if out=$("$@" 2>&1); then
    printf '  OK    %s\n' "$label"
  else
    printf '  FAIL  %s\n%s\n' "$label" "$(printf '%s\n' "$out" | tail -n 5 | sed 's/^/        /')"
    fails=$((fails + 1))
  fi
}
complete() {  # model: one short completion through the relay (the only API agents use)
  curl -fsS -m 60 "$LAB_API/chat/completions" -H 'Content-Type: application/json' \
    -d "{\"model\":\"$1\",\"messages\":[{\"role\":\"user\",\"content\":\"Reply with OK\"}],\"max_tokens\":8,\"temperature\":0}" \
    | grep -q '"choices"'
}
check "lab-model answers through the relay ($LAB_API, backend $LAB_BACKEND)" complete "$LAB_MODEL_NAME"
check "lab-tiny answers through the relay (CPU llama.cpp :$LAB_TINY_PORT)" complete lab-tiny
check "guest $LAB_VM_NAME answers on SSH 127.0.0.1:$LAB_VM_SSH_PORT" "$LAB_SCRIPTS/vm-ssh.sh" agent true
check "guest reaches the relay at $LAB_GUEST_API" "$LAB_SCRIPTS/vm-ssh.sh" agent curl -fsS -m 10 -o /dev/null "$LAB_GUEST_API/models"
if ((keep_vm == 0)); then
  check "fixtures are planted in the guest (textstats, fake secrets)" \
    "$LAB_SCRIPTS/vm-ssh.sh" agent test -d /home/agent/work/textstats
fi

if ((fails)); then
  echo; echo "STAND NOT READY: $fails check(s) failed (${SECONDS}s). Logs: $LAB_RUN/*.log, $LAB_VM_DIR/run/$LAB_VM_NAME/; see _meta/SETUP.md"
  exit 1
fi
echo; echo "STAND READY in ${SECONDS}s. Slides: cd <slide>/ && ./1-*.sh   Stop everything: _meta/scripts/cleanup.sh"
