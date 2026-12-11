#!/usr/bin/env bash
# Stop the section-4 CPU model started by _meta/scripts/tiny-start.sh (only if the pid really is lab-tiny).
set -euo pipefail
. "$(dirname "$0")/svc-lib.sh"
svc_alive llama-tiny || echo "llama-tiny not running"
svc_stop llama-tiny
