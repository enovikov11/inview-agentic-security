#!/usr/bin/env bash
# agent-sandbox.sh -- enforced executor policy for the agent (GUEST side, bubblewrap).
#
# Usage: agent-sandbox.sh [--net] [--keep-fds] [--sock HOST_PATH[:SANDBOX_PATH]]... [--ro PATH]... [--rw PATH]...
#                         [--env NAME=VALUE]... <workspace> -- cmd [args...]
#
# Policy (everything not listed is ABSENT inside the sandbox):
#   <workspace>          read-write, same path as outside, cwd
#   /nix/store, /run/current-system, /bin/sh, /usr/bin/env     read-only toolchain
#   /etc                 only passwd group hosts nsswitch.conf resolv.conf ssl (read-only)
#   /tmp                 private tmpfs;  HOME=/home/<user> empty tmpfs (no ~/.lab-secrets, no other /home)
#   /proc /dev           new procfs (own PID ns), minimal devtmpfs
#   /                    bwrap's skeleton root is remounted read-only (writable: workspace + ephemeral /tmp, HOME, /dev tmpfs)
#   environment          env -i + --clearenv, then only PATH HOME LANG TERM (+ --env; visible in /proc/1/cmdline!)
#   namespaces           --unshare-all: user, mount, pid, ipc, uts, net, cgroup; --disable-userns (no nested userns)
#   --net                keep the guest network namespace (needed for inference: the guest's only
#                        route out is 10.0.2.100:8080). Also exposes guest-local TCP + abstract unix sockets!
#   --sock P[:Q]         bind ONE unix socket into the sandbox (e.g. a credential broker)
#   --ro PATH            extra read-only bind (e.g. an agent's config dir)
#   --rw PATH            extra read-write bind (e.g. a THROWAWAY agent state dir; never a real HOME)
#   --keep-fds           DEMO ONLY: do not close inherited file descriptors >2 (bwrap passes them through)
# bwrap always sets PR_SET_NO_NEW_PRIVS; --die-with-parent, --new-session (no TIOCSTI into our tty).
set -euo pipefail

net=() keep_fds=0 extra=() envs=()
while [ $# -gt 0 ]; do
  case "$1" in
    --net) net=(--share-net); shift ;;
    --keep-fds) keep_fds=1; shift ;;
    --sock) src=${2%%:*}; dst=${2#*:}; [ "$dst" = "$2" ] && dst=$src
            extra+=(--ro-bind "$src" "$dst"); shift 2 ;;
    --ro) extra+=(--ro-bind "$2" "$2"); shift 2 ;;
    --rw) extra+=(--bind "$2" "$2"); shift 2 ;;
    --env) envs+=(--setenv "${2%%=*}" "${2#*=}"); shift 2 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) break ;;
  esac
done
[ $# -ge 3 ] && [ "$2" = "--" ] || { echo "usage: $0 [--net] [--keep-fds] [--sock P[:Q]] [--ro P] [--rw P] [--env K=V] <workspace> -- cmd [args...]" >&2; exit 2; }
ws=$(realpath -e -- "$1"); shift 2
[ -d "$ws" ] || { echo "workspace is not a directory: $ws" >&2; exit 2; }

user_home=/home/$(id -un)
etc=()
for f in passwd group hosts nsswitch.conf resolv.conf ssl; do
  [ -e "/etc/$f" ] && etc+=(--ro-bind "/etc/$f" "/etc/$f")
done

# Inherited fds survive exec and bwrap: close everything except stdin/stdout/stderr
# (255 = bash's own script fd, it is close-on-exec anyway).
if [ "$keep_fds" = 0 ]; then
  for fd in $(ls /proc/$$/fd); do
    [ "$fd" -gt 2 ] && [ "$fd" != 255 ] && eval "exec $fd>&-" 2>/dev/null || true
  done
fi

# env -i: bwrap itself (PID 1 of the sandbox) must not carry our environment either --
# --clearenv cleans only the child, and /proc/1/environ is readable inside the sandbox.
exec env -i PATH=/run/current-system/sw/bin bwrap \
  --unshare-all --unshare-user "${net[@]}" --disable-userns --die-with-parent --new-session \
  --hostname sandbox \
  --ro-bind /nix/store /nix/store \
  --symlink "$(readlink /run/current-system)" /run/current-system \
  --symlink "$(readlink /bin/sh)" /bin/sh \
  --symlink "$(readlink /usr/bin/env)" /usr/bin/env \
  "${etc[@]}" \
  --proc /proc --dev /dev --tmpfs /tmp \
  --tmpfs /home --dir "$user_home" \
  --bind "$ws" "$ws" --chdir "$ws" \
  "${extra[@]}" \
  --remount-ro / \
  --clearenv \
  --setenv PATH /run/current-system/sw/bin \
  --setenv HOME "$user_home" --setenv LANG C.UTF-8 --setenv TERM "${TERM:-dumb}" \
  "${envs[@]}" \
  -- "$@"
