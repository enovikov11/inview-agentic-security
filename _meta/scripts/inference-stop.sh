#!/usr/bin/env bash
# Stop inference services started by inference-start.sh.
#   _meta/scripts/inference-stop.sh [all|llamacpp|vllm|relay]   (default: all)
# Signals only a process whose command line is the service's own (svc-lib.sh); a stale pid file is just removed.
set -euo pipefail
. "$(dirname "$0")/svc-lib.sh"

case ${1:-all} in
  all) svc_stop relay; svc_stop llamacpp; svc_stop vllm; rm -f "$LAB_RUN/backend" "$LAB_RUN/relay.upstream" ;;
  relay) svc_stop relay; rm -f "$LAB_RUN/relay.upstream" ;;
  llamacpp|vllm) svc_stop "$1"; rm -f "$LAB_RUN/backend" ;;
  *) echo "usage: $0 [all|llamacpp|vllm|relay]" >&2; exit 2 ;;
esac
