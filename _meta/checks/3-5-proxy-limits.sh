#!/usr/bin/env bash
# Check 3-5-proxy-limits: runs the slide's 3 scripts (boundaries of the allowlist proxy, Unix-socket bypass of a netns),
# then the remaining invariants of the old network check (baseline redirect, IP literal, UDP/53, proxy log, teardown).
. "$(dirname "$0")/lib.sh"
clean() {
  local o; o=$(g root 'ip netns list | wc -l; nft list table inet netlab >/dev/null 2>&1 && echo TABLE; test -L /etc/hosts && echo HOSTS-LINK')
  if grep -qx 0 <<< "$(head -n 1 <<< "$o")" && ! grep -q TABLE <<< "$o" && grep -q HOSTS-LINK <<< "$o"
  then ok "$1: netlab torn down"; else bad "$1: netlab leftovers" "$(tr '\n' ' ' <<< "$o")"; fi
}

step 1 180
expect "1: labexec cannot resolve names itself" 'getent: не резолвится' "$OUT"
expect "1: UDP/53 to the slirp DNS blocked" 'communications error|host unreachable|timed out|no servers' "$OUT"
expect "1: CONNECT refused (ConnectPort 0)" 'CONNECT tunnel failed, response 403' "$OUT"
expect "1: redirect data->other: 2nd hop checked (403)" '^403 hops=1' "$OUT"
expect "1: IP literal of the ALLOWED host -> 403 (filter is by name)" '^403$' "$OUT"
expect "1: proxy log: refused other.lab.test" 'Proxying refused on filtered domain "other.lab.test"' "$OUT"
expect "1: proxy log: refused the IP literal" 'Proxying refused on filtered domain "10.77.1.10"' "$OUT"
clean "after 1"

step 2 180
expect "2: Host header spoof: proxy routes + rewrites Host by URL" 'server=data host-header=data.lab.test:8081' "$OUT"
expect "2: port is not filtered: proxy tried data.lab.test:22" 'Could not establish a connection to data.lab.test:22' "$OUT"
expect "2: allowed host accepts the POSTed FAKE token" 'DATA: received 48 bytes' "$OUT"
expect "2: data.lab.test logged the upload" 'data [0-9.]+ POST /upload host=data.lab.test:8081 body=48' "$OUT"
expect_not "2: the token itself is never printed" 'LAB-FAKE-TOKEN' "$OUT"
clean "after 2"

step 3 180
expect "3: netns only: nscd resolves a name missing from labexec hosts" '^10\.77\.1\.20 +STREAM other\.lab\.test' "$OUT"
expect "3: netns only: systemd --user bypass reaches the sink" '^SINK: got /via-user-bus$' "$OUT"
expect "3: hardened: name not resolvable" 'getent: не резолвится' "$OUT"
expect "3: hardened: no user bus" 'Failed to connect to user scope bus' "$OUT"
expect "3: netns only: bus visible via /proc/PID/root" '^naive: [1-9][0-9]* путей' "$OUT"
expect "3: own PID ns: no /proc/PID/root path to the bus" '^proxy: 0 путей' "$OUT"
expect_not "3: hardened request never reached the sink" 'GET /via-user-bus-2 ' "$OUT"
clean "after 3"

# --- remaining invariants of the old check (fresh topology, then teardown)
"$LAB_SCRIPTS/vm-push.sh" "$LAB_COMMON/netlab" /opt/netlab root > /dev/null
g root '/opt/netlab/netlab.sh down >/dev/null 2>&1; /opt/netlab/netlab.sh up >/dev/null' > /dev/null || bad "netlab up"
N=/opt/netlab/netlab.sh X=10.77.2.1:8888
o=$(g root "$N run base curl -sS -m5 -L 'http://data.lab.test:8081/go?to=http://other.lab.test:8081/via-redirect-base'")
expect "baseline (no proxy): client follows the redirect to the sink" 'SINK: got /via-redirect-base' "$o"
o=$(g root "$N run proxy curl -sS -m5 -L -x $X -o /dev/null -w '%{http_code}' 'http://data.lab.test:8081/go?to=http://other.lab.test:8081/via-redirect'")
expect "proxy: redirect to the sink -> 403" '^403$' "$o"
o=$(g root "$N run proxy curl -sS -m5 -x $X -o /dev/null -w '%{http_code}' http://10.77.1.20:8081/ip")
expect "IP literal of the forbidden host via proxy -> 403" '^403$' "$o"
o=$(g root "$N run proxy curl -sS -m5 -x $X -o /dev/null -w '%{http_code}' http://data.lab.test:8081/dict.txt")
expect "allowed host via proxy -> 200" '^200$' "$o"
o=$(g root 'cat /run/netlab/other.log')
expect_not "sink: nothing arrived via the proxy" 'via-redirect |GET /ip ' "$o"
o=$(g root "grep -c 'opening connection to other' /run/netlab/tinyproxy.log")
expect "proxy never resolved/connected to the forbidden name" '^0$' "$o"
o=$(g root "$N run proxy find /run/user /run/nscd -mindepth 1 | wc -l")
expect "hardened run: /run/user and /run/nscd are empty tmpfs" '^0$' "$o"
g root "$N down" > /dev/null
clean "final"
finish
