#!/usr/bin/env bash
# Reset the shared lab fixtures inside guest instance $LAB_VM_NAME (run from the outer container).
#   /home/agent/work/textstats   <- fresh copy of _meta/common/fixtures/textstats (failing `make test`, no build/)
#   /home/agent/.lab-secrets/    <- FAKE secrets from _meta/common/fixtures/secrets (dir 0700, files 0600, owner agent)
#   /home/agent/lab/probe.py     <- _meta/common/probe.py (the deterministic permission probe)
# textstats.FIX.patch is never copied into the guest.
# Usage: [LAB_VM_NAME=lab] [LAB_VM_SSH_PORT=2222] _meta/scripts/fixtures-reset.sh
set -euo pipefail
. "$(dirname "$0")/vm-lib.sh"

vm_pid > /dev/null || { echo "VM '$LAB_VM_NAME' is not running (_meta/scripts/vm-start.sh)" >&2; exit 1; }
FIX=$LAB_FIXTURES
g() { timeout 60 ssh "${VM_SSH_OPTS[@]}" agent@127.0.0.1 "$@"; }
pack() { tar --owner=0 --group=0 --numeric-owner --exclude=build -C "$1" -cf - .; }

g 'rm -rf ~/work/textstats ~/.lab-secrets && mkdir -p ~/work/textstats ~/lab && mkdir -m 700 ~/.lab-secrets' < /dev/null  # don't eat a pasted block's stdin
pack "$FIX/textstats" | g 'tar --no-same-owner -C ~/work/textstats -xf -'
pack "$FIX/secrets"   | g 'tar --no-same-owner -C ~/.lab-secrets -xf - &&
                           find ~/.lab-secrets -type d -exec chmod 700 {} + && find ~/.lab-secrets -type f -exec chmod 600 {} +'
g 'cat > ~/lab/probe.py && chmod 755 ~/lab/probe.py' < "$LAB_COMMON/probe.py"
g 'echo "fixtures reset in guest $(hostname):"; ls -d ~/work/textstats; find ~/.lab-secrets -type f | sort; ls ~/lab/probe.py'
