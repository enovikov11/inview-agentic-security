#!/usr/bin/env bash
# GUEST side, user agent. Rootless-Podman wrapper for the real coding agent pi, used as WRAP of
# _meta/common/agent/pi-run.sh (it substitutes @WORKDIR@ / @CFG@); the slide scripts push it to ~/lab/2-5:
#   WRAP="$HOME/lab/2-5/podman-pi.sh @WORKDIR@ @CFG@ --" ~/agent/pi-run.sh <workdir> <prompt-file>
# Usage: podman-pi.sh <workdir> <cfgdir> -- cmd...
# What the container gets, and nothing more:
#   rootfs        localhost/labbox (offline image), --read-only; writable only: empty tmpfs /tmp (+ podman's
#                 default --read-only-tmpfs: tmpfs /var/tmp, /run, /dev/shm; all ephemeral, charged to --memory)
#   /nix/store    guest store bind-mounted READ-ONLY: a deliberate passthrough of pi + node + gcc/make closure
#                 (immutable, world-readable, no secrets in it; the guest has no credentials in its store)
#   <workdir> rw  the textstats workspace (same path as in the guest), the only persistent writable place
#   <cfgdir>  rw  pi-run.sh's throwaway config/HOME/TMPDIR under /tmp (models.json with a dummy API key)
#   NOT mounted   /home/agent (so no ~/.lab-secrets, ~/.ssh, ~/.bashrc), podman/systemd sockets, /run/user
#   privileges    container root = guest uid 1000 (agent) via the userns; --cap-drop=all, no-new-privileges
#   resources     cgroup v2 (delegated to user@1000): --memory 2g --pids-limit 512
#   network       DEFAULT rootless network = pasta: a copy of the guest's eth0/route, i.e. exactly the guest's
#                 outbound reach. In this VM that is only 10.0.2.100:8080 (inference relay, QEMU restrict=on);
#                 pi's bash tool shares it. Not a zero-network executor.
set -euo pipefail
[ $# -ge 4 ] && [ "$3" = "--" ] || { head -n 5 "$0" | tail -n 4 >&2; exit 2; }
wd=$1 cfg=$2; shift 3
exec podman run --rm -i --init --name "pi-$$" \
  --read-only --tmpfs /tmp \
  --cap-drop=all --security-opt no-new-privileges \
  --memory 2g --pids-limit 512 \
  -v /nix/store:/nix/store:ro \
  -v "$wd:$wd" -v "$cfg:$cfg" -w "$wd" \
  localhost/labbox:latest "$@"
