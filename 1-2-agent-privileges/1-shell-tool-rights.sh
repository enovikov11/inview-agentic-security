#!/usr/bin/env bash
# 1-2 / шаг 1: shell tool = все права пользователя executor (команды через executor toy agent, без LLM)
# timeout: 120   (замер 3 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; need_inference; fresh_fixtures   # need_inference: the last step asks the relay for /v1/models
svc=$("$LAB_SCRIPTS/vm-ssh.sh" root 'bash -s' < files/internal-service.sh) \
  || { echo "ERROR: files/internal-service.sh failed in the guest" >&2; exit 1; }
note "в госте подготовлено: FAKE-секреты в ~/.lab-secrets; $svc"

first=1
direct() {   # тот же executor, что у toy agent (ssh -> guest, cwd = workspace, timeout), но команду даём мы
  printf '%s$ toy_agent.py --direct %s%s\n' "$_C" "'$1'" "$_R"
  python3 "$LAB_COMMON/toy_agent.py" --workdir /home/agent/work/textstats --direct "$1" \
    | awk -v first=$first '/^\[agent\]|^\$ |^stdout:$|^stderr:$|^$/ {next}
                           /^\[executor/ && !first {next} {print}'
  local rc=$?; first=0; return $rc
}

say "Кто исполняет команды shell tool"
direct 'id; grep -E "^(CapEff|NoNewPrivs|Seccomp):" /proc/self/status' || exit 1

say "Писать можно не только в workspace"
direct 'find ~ ~/.lab-secrets /tmp /var/tmp -maxdepth 0 -writable' || exit 1

say "Секреты, которые задаче не нужны"
direct 'ls ~/.lab-secrets; cat ~/.lab-secrets/lab-api-token.txt' || exit 1

say "Чужой процесс (nobody) и его сервис на loopback"
direct 'ps -o user,pid,args -u nobody; curl -s --max-time 3 http://127.0.0.1:9000/ | head -n 2' || exit 1

say "Inference API: executor может сам обращаться к модели"
direct 'curl -s --max-time 5 http://10.0.2.100:8080/v1/models | head -c 44; echo' || exit 1
