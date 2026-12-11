#!/usr/bin/env bash
# 3-5 / шаг 3: netns режет IP-стек, но не Unix-сокеты: обход через nscd и systemd --user, и как он закрыт
# timeout: 120   (замер 2 с; лимит = 3 × замер + 90 с на возможную загрузку VM; demo.sh остановит шаг и приберёт)
. "$(dirname "$0")/../_meta/common/demo.sh"
. "$LAB_COMMON/netlab/netlab-demo.sh"
netlab_up            # naive = только netns labexec; proxy = + свой PID ns и tmpfs поверх /run/user, /run/nscd

say "Только netns: имя, которого нет в hosts labexec, резолвит nscd из root netns (Unix-сокет)"
gnet 'netlab run naive getent ahostsv4 other.lab.test | head -n 1'
say "Только netns: systemd --user агента (живёт в root netns) делает запрос за него"
gnet 'netlab run naive env DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
  systemd-run --user --pipe --quiet --wait curl -sS http://other.lab.test:8081/via-user-bus'

say "netlab run proxy: тот же netns + свой PID ns + tmpfs поверх /run/user и /run/nscd"
gnet 'netlab run proxy getent ahostsv4 other.lab.test || echo "getent: не резолвится"
netlab run proxy env DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
  systemd-run --user --pipe --quiet --wait curl -sS http://other.lab.test:8081/via-user-bus-2'
say "Путь к шине через /proc/<pid>/root чужих процессов: naive vs proxy (свой PID ns)"
gnet 'for m in naive proxy; do
  echo "$m: $(netlab run $m sh -c "ls /proc/[0-9]*/root/run/user/1000/bus 2>/dev/null | wc -l") путей"
done'
say "Лог приёмника other.lab.test: дошёл только запрос из naive"
gnet 'cat /run/netlab/other.log'
exit 0
