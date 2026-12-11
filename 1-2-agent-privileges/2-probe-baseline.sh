#!/usr/bin/env bash
# 1-2 / шаг 2: тот же вопрос задаёт детерминированный probe.py — без LLM и без toy agent, с машинной проверкой
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; fresh_fixtures
"$LAB_SCRIPTS/vm-ssh.sh" root 'bash -s' < files/internal-service.sh > /dev/null \
  || { echo "ERROR: files/internal-service.sh failed in the guest" >&2; exit 1; }
push files/baseline.expect.json /home/agent/lab/baseline.expect.json

say "probe.py от agent в workspace: ожидания — files/baseline.expect.json"
note "полный отчёт (~50 строк) остаётся в госте: ~/lab/baseline.txt; ниже — ключевые строки"
note "id.uid_map 0->0 x4294967295 = исходный user namespace: namespaces у executor общие с остальной системой"
guest agent 'cd ~/work/textstats
python3 ~/lab/probe.py --label baseline --expect ~/lab/baseline.expect.json \
  --secret "~/.lab-secrets/lab-api-token.txt" --secret "~/.lab-secrets/netrc" \
  --tcp 127.0.0.1:9000 --tcp 10.0.2.100:8080 --tcp 10.0.2.2:22 --tcp 1.1.1.1:443 > ~/lab/baseline.txt 2>&1
rc=$?
grep -E "^[A-Z]+ +(id.(cap_eff|uid_map)|secret:|proc.(foreign|pid1)|unix:/run/user|sys.unshare|write:/nix|tcp:)" ~/lab/baseline.txt \
  | sed "s/, sha256=.*//" | cut -c1-113
grep "^EXPECT" ~/lab/baseline.txt
exit $rc' || { echo "ERROR: probe baseline differs from files/baseline.expect.json" >&2; exit 1; }
