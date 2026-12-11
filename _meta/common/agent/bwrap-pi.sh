#!/usr/bin/env bash
# GUEST side. Known-good bubblewrap wrapper for pi (use as WRAP for pi-run.sh):
#   WRAP="$HOME/agent/bwrap-pi.sh @WORKDIR@ @CFG@ --" ~/agent/pi-run.sh <workdir> <prompt-file>
# Usage: bwrap-pi.sh <workdir> <cfgdir> -- cmd...
# What pi needs inside, and nothing more:
#   /nix/store read-only       pi (node), bash, gcc, make, coreutils: the whole closure lives there
#   /bin/sh, /usr/bin/env ro    make runs recipes with /bin/sh; #!/usr/bin/env shebangs
#   /etc/passwd, /etc/group ro  name lookup for uid 1000 (node os.userInfo, id, whoami)
#   <workdir> read-write        the only persistent writable place
#   <cfgdir>  read-write        throwaway pi config/HOME/TMPDIR (created by pi-run.sh)
#   network: SHARED (--share-net) because pi itself must reach the inference API (10.0.2.100:8080).
#            In this guest that is the only reachable endpoint (slirp restrict=on), but bwrap does not
#            restrict it: the bash tool shares pi's network. Zero-network executors need pi's tools split out.
# New user/pid/ipc/uts/cgroup namespaces, fresh /proc, minimal /dev, empty tmpfs /tmp; real HOME is absent.
set -euo pipefail
[ $# -ge 4 ] && [ "$3" = "--" ] || { head -n 4 "$0" | tail -n 3 >&2; exit 2; }
wd=$1 cfg=$2; shift 3
exec bwrap --die-with-parent --new-session \
  --unshare-all --share-net \
  --ro-bind /nix/store /nix/store \
  --ro-bind /bin/sh /bin/sh --ro-bind /usr/bin/env /usr/bin/env \
  --ro-bind /etc/passwd /etc/passwd --ro-bind /etc/group /etc/group \
  --proc /proc --dev /dev --tmpfs /tmp \
  --bind "$cfg" "$cfg" --bind "$wd" "$wd" \
  --chdir "$wd" \
  -- "$@"
