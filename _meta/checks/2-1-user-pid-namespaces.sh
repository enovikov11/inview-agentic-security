#!/usr/bin/env bash
# Check for slide 2-1 (user + pid namespaces): runs the slide scripts, then re-verifies the invariants directly.
. "$(dirname "$0")/lib.sh"

step 1 120
expect "outside: uid 1000"                      'uid=1000\(agent\)' "$OUT"
expect "outside: CapEff 0"                      'CapEff:[[:space:]]+0000000000000000' "$OUT"
expect "userns: uid 0 inside"                   'uid=0\(root\) gid=0\(root\)' "$OUT"
expect "userns: uid_map 0 -> 1000 x1"           '^[[:space:]]+0[[:space:]]+1000[[:space:]]+1$' "$OUT"
expect "userns: full CapEff"                    'CapEff:[[:space:]]+000001ffffffffff' "$OUT"
expect "userns: /root owned by nobody"          'nobody[[:space:]]+nogroup.*/root$' "$OUT"
expect "userns: /etc/shadow denied"             'cat: /etc/shadow: Permission denied' "$OUT"
expect "userns: hostname of guest UTS denied"   'hostname: you must be root to change the host name' "$OUT"
expect "userns: modprobe denied"                "could not insert 'dummy': Operation not permitted" "$OUT"
expect "uts: hostname changed only inside"      '^sandbox labguest$' "$(grep -E '^(sandbox|labguest)$' <<< "$OUT" | paste -sd' ')"

step 2 120
expect "pidns: own PID 1"                       '^мой PID: 1$' "$OUT"
expect "pidns w/o --mount-proc: ps -p 1 = systemd" '^[[:space:]]+1 systemd$' "$OUT"
expect "pidns w/o --mount-proc: many pids"      '^[0-9]{3}$' "$OUT"
expect "pidns --mount-proc: ps -ef is PID 1"    '^root[[:space:]]+1[[:space:]]+0 .*ps -ef$' "$OUT"

# --- direct invariants (ported from the old check; independent of the script output)
U='unshare --user --map-root-user'
expect "direct: hostname in host UTS -> rc 1"   '^rc=1$' "$(g "$U hostname lab-evil 2>/dev/null; echo rc=\$?")"
expect "direct: uts change did not leak"        '^labguest$' "$(g hostname)"
expect "direct: kernel.* sysctl write denied"   'Permission denied' "$(g "$U sh -c 'echo 1 > /proc/sys/kernel/sysrq'")"
out=$(g "$U --pid --fork --mount-proc bash -c 'ps -e --no-headers | wc -l; true'")
expect "direct: --mount-proc shows 1-3 pids"    '^[1-3]$' "$out"
out=$(g "$U --pid --fork bash -c 'echo \$\$ \$(ps -o comm= -p 1) \$(ls /proc | grep -c \"^[0-9]\")'")
expect "direct: pidns w/o mount-proc: \$\$=1 but old /proc" '^1 systemd [0-9]{2,}$' "$out"
finish
