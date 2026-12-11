#!/usr/bin/env bash
# Copy a local file or directory into guest instance $LAB_VM_NAME over SSH (tar stream).
# This is the only way files enter the guest: there are no shared folders.
# Usage: [LAB_VM_NAME=lab] _meta/scripts/vm-push.sh <local path> <guest path> [agent|root]
#   directory: its CONTENTS are copied into <guest path> (created if missing), like `cp -r src/. dst/`
#   file:      written to <guest path>; if <guest path> ends with '/' or is a guest directory, into it
#   files are owned by the guest user (default agent); local owners are not transferred
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"

[ $# -ge 2 ] && [ $# -le 3 ] || { head -n 7 "$0" | tail -n 5 >&2; exit 2; }
src=$1 dst=$2 user=${3:-agent}
case "$user" in root | agent) ;; *) echo "user must be agent or root" >&2; exit 2 ;; esac
[ -e "$src" ] || { echo "no such local path: $src" >&2; exit 1; }
vm_pid > /dev/null || { echo "VM '$LAB_VM_NAME' is not running" >&2; exit 1; }

q() { printf '%q' "$1"; }
if [ -d "$src" ]; then
  tar --owner=0 --group=0 --numeric-owner -C "$src" -cf - . \
    | ssh "${VM_SSH_OPTS[@]}" "$user@127.0.0.1" \
        "mkdir -p -- $(q "$dst") && tar --no-same-owner --warning=no-timestamp -C $(q "$dst") -xf -"
else
  name=$(basename -- "$src")
  mode=$(stat -c %a -- "$src")
  ssh "${VM_SSH_OPTS[@]}" "$user@127.0.0.1" \
    "d=$(q "$dst"); case \"\$d\" in */) d=\"\$d\"$(q "$name") ;; *) [ -d \"\$d\" ] && d=\"\$d\"/$(q "$name") ;; esac;
     mkdir -p -- \"\$(dirname -- \"\$d\")\" && cat > \"\$d\" && chmod $mode -- \"\$d\" && echo \"\$d\"" < "$src" > /dev/null
fi
echo "pushed $src -> $user@guest:$dst"
