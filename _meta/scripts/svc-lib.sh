# Process helpers for the inference services: vllm, llamacpp, relay, llama-tiny. Sourced, not executed.
# A pid file in $LAB_RUN is trusted only if that process is alive AND its command line is the service's own.
# Why: $LAB_RUN lives on /work and survives a container restart, while pid numbers start over and get reused;
# a bare `kill -0` would then report a stranger as "already running", and the stop scripts would signal it.
# shellcheck shell=bash
# shellcheck source=../common/lab.env
. "$(dirname "${BASH_SOURCE[0]}")/../common/lab.env"

svc_pattern() {  # glob the space-joined /proc/<pid>/cmdline must match (both before and after the exec chain)
  case $1 in
    vllm) echo '*vllm*serve*' ;;                                  # bash vllm-serve.sh -> python .../bin/vllm serve
    llamacpp) echo "*llama-server*--alias $LAB_MODEL_NAME *" ;;
    llama-tiny) echo '*llama-server*--alias lab-tiny *' ;;
    relay) echo '*inference_relay.py*' ;;
    *) return 1 ;;
  esac
}

# svc_pid NAME: print the pid and return 0 only if NAME is running (pid file + live process + its command line).
svc_pid() {
  local f=$LAB_RUN/$1.pid pid cmd pat
  pat=$(svc_pattern "$1") || return 1
  [[ -s $f ]] || return 1
  pid=$(<"$f")
  [[ $pid =~ ^[0-9]+$ ]] || return 1
  cmd=$(tr '\0' ' ' 2>/dev/null <"/proc/$pid/cmdline") || return 1
  # shellcheck disable=SC2053  # $pat is a glob on purpose
  [[ $cmd == $pat ]] || return 1
  echo "$pid"
}
svc_alive() { svc_pid "$1" >/dev/null; }

# svc_stop NAME: TERM (KILL after 30 s) the service if it is ours; drop its pid file either way.
svc_stop() {
  local pid
  if pid=$(svc_pid "$1"); then
    kill -TERM "$pid" 2>/dev/null || true
    for _ in $(seq 60); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    if kill -0 "$pid" 2>/dev/null; then echo "$1: SIGKILL"; kill -KILL "$pid" 2>/dev/null || true; fi
    echo "stopped $1 (pid $pid)"
  elif [[ -f $LAB_RUN/$1.pid ]]; then
    echo "$1: stale pid file removed (pid $(<"$LAB_RUN/$1.pid") is not $1)"
  fi
  rm -f "$LAB_RUN/$1.pid"
}
