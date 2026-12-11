#!/usr/bin/env bash
# Presenter mode: the lecture as numbered screens (title, each slide's README, each of its N-*.sh).
#   → / Enter  next (a step runs when reached; keys are locked until it ends, its time limit always ends it)
#   ←          back        ↑ ↓  list of all screens        q q  quit
#   _meta/present.sh             resume where you left off (position, clock, results: _meta/run/presenter.json)
#   _meta/present.sh --new       start the lecture over (clock starts with the first →)
#   _meta/present.sh 2-3 | 17    open slide 2-3 / screen 17
# Run it inside the stand's container; nix develop is entered automatically.
set -euo pipefail
META=$(cd "$(dirname "$0")" && pwd)
if [[ -z ${LAB_DEVSHELL:-} && -z ${_LAB_PRESENT_REEXEC:-} ]]; then
  export LAB_META=$META _LAB_PRESENT_REEXEC=1 PATH="$PATH:/usr/bin"
  exec nix develop "$META" --accept-flake-config --option warn-dirty false --quiet --command bash "$0" "$@"
fi
exec python3 "$META/common/presenter.py" "$@"
