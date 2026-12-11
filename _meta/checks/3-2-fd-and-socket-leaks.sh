#!/usr/bin/env bash
# Check 3-2-fd-and-socket-leaks: inherited fd passes through bwrap, a bound admin socket executes outside,
# --net exposes guest-local TCP + abstract unix sockets; the defaults (fds closed, nothing bound, no net) hold.
. "$(dirname "$0")/lib.sh"
sec() { awk -v a="$1" -v b="${2:-@@none@@}" 'index($0, a) == 1 { p = 1 } index($0, b) == 1 { p = 0 } p' <<< "$OUT"; }
TOK='LAB-FAKE-TOKEN-[0-9a-f]{32}'

step 1 120
keep=$(sec '== 1.' '== 2.') dflt=$(sec '== 2.')
expect "fd: path is absent in the sandbox"         'cat: /home/agent/.lab-secrets/lab-api-token.txt: No such file or directory' "$keep"
expect "fd: /proc/self/fd/3 points to the secret"  '^/home/agent/.lab-secrets/lab-api-token.txt$' "$keep"
expect "fd: --keep-fds leaks the token"            "^$TOK$" "$keep"
expect "fd: default closes fds > 2"                '3: Bad file descriptor' "$dflt"
expect_not "fd: default leaks nothing"             "$TOK" "$dflt"

step 2 120
bound=$(sec '== 1.' '== 2.') unbound=$(sec '== 2.')
expect "sock: sandbox hostname is 'sandbox'"       '^sandbox$' "$bound"
expect "sock: token file absent in the sandbox"    'cat: /home/agent/.lab-secrets/lab-api-token.txt: No such file or directory' "$bound"
expect "sock: command ran outside (guest hostname)" '^labguest$' "$bound"
expect "sock: bound admin socket leaks the token"  "^$TOK$" "$bound"
expect_not "sock: demo sandbox has no --net"      'agent-sandbox.sh --net' "$OUT"
expect "sock: not bound -> path absent"            'admin.sock.*No such file or directory' "$unbound"
expect_not "sock: not bound -> no token"           "$TOK" "$unbound"

step 3 120
nonet=$(sec '--- agent-sandbox.sh' '--- agent-sandbox.sh --net') net=$(sec '--- agent-sandbox.sh --net')
expect "no --net: abstract socket refused"         'E connect\(.*lab-admin.*Connection refused' "$nonet"
expect "no --net: guest 127.0.0.1 refused"         'E TCP:127.0.0.1:8098: Connection refused' "$nonet"
expect_not "no --net: nothing reached"             'reached' "$nonet"
expect "--net: abstract socket reached"            '^reached abstract @lab-admin$' "$net"
expect "--net: guest-local TCP reached"            '^reached tcp 127.0.0.1 8098$' "$net"

expect "no demo listeners left in the guest"       '^none$' \
  "$(g 'pgrep -u agent -f "socat (UNIX|ABSTRACT|TCP)-LISTEN" > /dev/null && echo left || echo none')"
finish
