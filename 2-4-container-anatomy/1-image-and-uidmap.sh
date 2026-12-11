#!/usr/bin/env bash
# 2-4 / шаг 1: офлайн-образ labbox, uid map rootless podman (newuidmap с file caps), rootfs из образа
# timeout: 120   (замер 10 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
need_vm

say "Образ загружается офлайн: у гостя нет интернета"
guest agent 'podman load -q -i /etc/lab/images/labbox.tar
podman images --format "{{.Repository}}:{{.Tag}}  {{.Size}}"' || exit 1

say "uid map: «root» контейнера = agent (uid 1000), uid 1..65536 → 100000+ из /etc/subuid"
guest agent 'grep agent /etc/subuid'
note "карту пишет newuidmap: не setuid-root, а file capabilities"
guest agent 'ls -l /run/wrappers/bin/newuidmap | cut -c1-10; getcap /run/wrappers/bin/newuidmap'
guest agent 'podman unshare cat /proc/self/uid_map' || exit 1

say "Внутри: uid 0, rootfs из образа, HOME гостя не виден"
guest agent 'podman run --rm labbox sh -c "id; ls -C /; ls /home/agent"'
exit 0
