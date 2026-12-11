#!/usr/bin/env bash
# 2-5 / шаг 3: контейнер для настоящего агента pi (files/podman-pi.sh) — что увидит его bash tool
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
fresh_fixtures
quiet agent 'podman image exists labbox || podman load -q -i /etc/lab/images/labbox.tar >/dev/null'
push files /home/agent/lab/2-5

say "Конфигурация контейнера агента"
run grep -A6 '^exec podman' files/podman-pi.sh

say "probe внутри этого контейнера (вместо pi)"
guest agent 'cd ~/work/textstats; cfg=$(mktemp -d)
~/lab/2-5/podman-pi.sh "$PWD" "$cfg" -- python3 - --secret /home/agent/.lab-secrets/lab-api-token.txt \
  --write / --write /nix/store --tcp 10.0.2.100:8080 --tcp 10.0.2.2:22 < ~/lab/probe.py \
  | grep -E "secret:|write:/|workspace_write|cap_eff|tcp:"; rm -rf "$cfg"'
