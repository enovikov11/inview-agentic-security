#!/usr/bin/env bash
# 3-4 / шаг 3: агент в labexec не может снять ограничения — нет CAP_NET_ADMIN над этим netns
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
. "$LAB_COMMON/netlab/netlab-demo.sh"
netlab_up

say "Агент пытается прочитать и сбросить правила, поменять маршрут"
gnet 'netlab run proxy nft list ruleset 2>&1 | head -n 1
netlab run proxy nft flush ruleset 2>&1 | head -n 1
netlab run proxy ip route del default'
say "Сам шлюз — тоже цель: sshd гостя на 10.77.2.1:22 закрыт (цепочка input)"
gnet 'netlab run proxy curl -sS -m3 telnet://10.77.2.1:22'
say "Свой netns (unshare -rn) агент создать может — но он пустой"
gnet 'netlab run proxy unshare -rn ip -br link'
exit 0
