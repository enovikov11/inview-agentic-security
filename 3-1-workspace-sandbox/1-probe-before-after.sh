#!/usr/bin/env bash
# 3-1 / шаг 1: один и тот же probe.py — сначала как agent в guest, потом внутри agent-sandbox.sh (bwrap)
# timeout: 120   (замер 3 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures
push "$LAB_COMMON/sandbox/agent-sandbox.sh" /home/agent/lab/sandbox/agent-sandbox.sh
P='python3 - --secret ~/.lab-secrets/lab-api-token.txt --path ~ --workspace . < ~/lab/probe.py'
F="grep -E 'secret:|list:/home|env.count|proc.vis|unix:|write:/etc|workspace_w|net.int' | cut -c1-100"

say "1. probe в guest как agent, без sandbox"
guest agent "cd ~/work/textstats
$P | $F"

say "2. тот же probe внутри sandbox: workspace — rw, остального нет"
guest agent "cd ~/work/textstats
~/lab/sandbox/agent-sandbox.sh . -- $P | $F"

say "3. полезная работа идёт: toolchain read-only, сборка пишет в workspace"
guest agent 'cd ~/work/textstats
~/lab/sandbox/agent-sandbox.sh . -- make 2>&1 | tail -n 1
ls -l build/textstats | cut -c1-60'
note "политика: _meta/common/sandbox/agent-sandbox.sh (bwrap --unshare-all, env -i, --remount-ro /, пустой HOME)"
