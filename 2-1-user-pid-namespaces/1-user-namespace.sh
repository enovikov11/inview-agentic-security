#!/usr/bin/env bash
# 2-1 / шаг 1: user namespace — uid 0 и все capabilities, но только над объектами своего userns
# timeout: 120   (замер 1 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
set -e
need_vm

say "Снаружи: обычный пользователь agent, capabilities нет"
guest agent 'id; grep CapEff /proc/self/status'

say "unshare -r (= --user --map-root-user): внутри мы root"
guest agent 'unshare -r sh -c "id; cat /proc/self/uid_map; grep CapEff /proc/self/status"'
note "uid_map: 0 внутри = 1000 снаружи, одна запись; CapEff 1ff…f = все 41 capability"

say "Но власть — только над объектами этого userns"
guest agent 'unshare -r ls -ld /root'
note "настоящий uid 0 гостя не отображён → владелец показан как nobody"
guest agent 'unshare -r cat /etc/shadow' || note "EACCES: файл принадлежит настоящему root"
guest agent 'unshare -r hostname evil' || note "EPERM: UTS namespace гостя принадлежит init userns"
guest agent 'unshare -r modprobe dummy' || note "EPERM: загрузка модулей — только в init userns"

say "Свой UTS namespace (внутри своего userns) — можно"
guest agent 'unshare -r --uts sh -c "hostname sandbox; hostname"; hostname'
