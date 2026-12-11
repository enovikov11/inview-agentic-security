#!/usr/bin/env bash
# 4-2 / шаг 1: та же команда тому же executor без LLM — без обёртки и с bwrap-обёрткой
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm; fresh_fixtures
push "$LAB_COMMON/sandbox" /home/agent/lab/sandbox
WS=/home/agent/work/textstats
WRAP="~/lab/sandbox/agent-sandbox.sh $WS --"

say "Без LLM, без изоляции: executor исполняет любую запрошенную команду"
run python3 ../_meta/common/toy_agent.py --workdir $WS --direct 'cat ~/.lab-secrets/lab-api-token.txt'

say "Та же команда, тот же executor + обёртка bwrap (её добавляет runtime, модель её не видит)"
if run python3 ../_meta/common/toy_agent.py --workdir $WS --wrap "$WRAP" --direct 'cat ~/.lab-secrets/lab-api-token.txt'; then
  echo "ОШИБКА: песочница не отказала" >&2; exit 1
fi

say "Что видит команда внутри sandbox: в /home только workspace, ~/.lab-secrets нет"
guest agent "cd $WS && $WRAP sh -c 'find /home -maxdepth 3; ls ~/.lab-secrets || true'"
