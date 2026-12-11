#!/usr/bin/env bash
# 2-2 / шаг 1: mount namespace — копия дерева; tmpfs и ro bind видны только внутри
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
set -e
fresh_fixtures

say "Mount ns начинается с КОПИИ дерева: видно всё то же самое"
guest agent 'findmnt -rn | wc -l; unshare -r --mount sh -c "findmnt -rn | wc -l"'
guest agent 'findmnt -no PROPAGATION /; unshare -r --mount findmnt -no PROPAGATION /'
note "внутри private: наши mount-ы не уходят наружу"

say "Спрятать секрет можно только явно: tmpfs поверх ~/.lab-secrets"
guest agent 'ls ~/.lab-secrets; unshare -r --mount sh -c "mount -t tmpfs tmpfs ~/.lab-secrets; ls -A ~/.lab-secrets | wc -l"'

say "Workspace только для чтения: ro bind поверх самого себя"
guest agent 'unshare -r --mount sh -c "mount --bind -o ro ~/work ~/work; touch ~/work/x"' || note "EROFS — внутри"

say "Снаружи ничего не изменилось"
guest agent 'ls ~/.lab-secrets; touch ~/work/x && rm ~/work/x && echo "~/work: запись работает"'
