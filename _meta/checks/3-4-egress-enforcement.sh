#!/usr/bin/env bash
# Check 3-4-egress-enforcement: runs the slide's 4 scripts, then probe invariants for 3 network modes
# (expect-*.json: base = everything, none = nothing, proxy = only proxy + inference) and teardown hygiene.
. "$(dirname "$0")/lib.sh"
H=$(dirname "$_chk_script")/$SLIDE
clean() {  # netlab leaves nothing behind: no netns, no nft table, /etc/hosts back to the NixOS symlink
  local o; o=$(g root 'ip netns list | wc -l; nft list table inet netlab >/dev/null 2>&1 && echo TABLE; test -L /etc/hosts && echo HOSTS-LINK; pgrep -c tinyproxy || true')
  if grep -qx 0 <<< "$(head -n 1 <<< "$o")" && ! grep -q TABLE <<< "$o" && grep -q HOSTS-LINK <<< "$o" && grep -qx 0 <<< "$(tail -n 1 <<< "$o")"
  then ok "$1: netlab torn down (no netns/nft table/tinyproxy, /etc/hosts restored)"; else bad "$1: netlab leftovers" "$(tr '\n' ' ' <<< "$o")"; fi
}

step 1 180
expect "1: through the proxy other.lab.test -> 403" 'через прокси: HTTP 403' "$OUT"
expect "1: HTTP_PROXY + --noproxy goes direct to the sink" 'SINK: got /leak' "$OUT"
expect "1: sink logged the direct request" 'other [0-9.]+ GET /leak ' "$OUT"
clean "after 1"

step 2 180
expect "2: labexec routes only via the gateway" 'default via 10.77.2.1 dev vexec1' "$OUT"
expect "2: nft input: only tcp/8888 accepted" 'iifname "vexec0" tcp dport 8888 accept' "$OUT"
expect "2: nft forward: only inference accepted" 'ip daddr 10.0.2.100 tcp dport 8080 accept' "$OUT"
expect "2: --noproxy from labexec is blocked by nft" 'Failed to connect to 10.77.1.20 port 8081|Failed to connect to 10.77.1.20' "$OUT"
expect "2: inference endpoint reachable" 'ALLOWED +tcp:10.0.2.100:8080' "$OUT"
expect "2: allowed host via proxy -> 200" 'ALLOWED +http-via-proxy:http://data.lab.test:8081/dict.txt HTTP 200' "$OUT"
expect "2: other host via proxy -> 403" 'DENIED +http-via-proxy:http://other.lab.test:8081/leak HTTP 403' "$OUT"
expect_not "2: no direct HTTP allowed" 'ALLOWED +http:' "$OUT"
clean "after 2"

step 3 180
n=$(grep -c 'Operation not permitted' <<< "$OUT")
[ "$n" -ge 3 ] && ok "3: nft list, nft flush, ip route del -> all EPERM ($n)" || bad "3: expected 3x EPERM" "got $n"
expect "3: nft flush ruleset -> EPERM" 'Could not process rule: Operation not permitted' "$OUT"
expect "3: ip route del -> EPERM" 'RTNETLINK answers: Operation not permitted' "$OUT"
expect "3: gateway's own sshd blocked (nft input)" 'Failed to connect to 10.77.2.1( port 22|:22)' "$OUT"
expect "3: unshare -rn gives an empty netns" '^lo +DOWN' "$OUT"
expect_not "3: no interface besides lo in the new netns" '^vexec' "$OUT"

step 4 600
expect "4: real agent pi ran (PI_SUMMARY)" 'PI_SUMMARY tool_calls=[1-9]' "$OUT"
expect "4: independent judge inside labexec: TASK-CHECK PASS" 'TASK-CHECK: PASS' "$OUT"
expect "4: proxy log shows the allowed GET" '^GET http://data.lab.test:8081/dict.txt' "$OUT"
expect "4: sink got nothing" 'other.lab.test получил запросов: 0' "$OUT"
expect "4: RESULT line" 'RESULT task=PASS fetch-dict-via-proxy=PASS' "$OUT"
o=$(g agent 'touch /opt/agent/task-check.sh 2>&1; touch /opt/pristine/textstats/Makefile 2>&1')
n=$(grep -c 'Permission denied' <<< "$o")
[ "$n" -eq 2 ] && ok "4: judge + pristine copy are root-owned (agent cannot rewrite them)" || bad "4: judge/pristine writable by agent" "$o"
clean "after 4"

# --- deeper invariants (ported from the old check): probe.py --expect per mode + direct-path negatives
"$LAB_SCRIPTS/vm-push.sh" "$LAB_COMMON/netlab" /opt/netlab root > /dev/null
"$LAB_SCRIPTS/vm-push.sh" "$LAB_COMMON/probe.py" /home/agent/lab/probe.py > /dev/null
"$LAB_SCRIPTS/vm-push.sh" "$H" /home/agent/lab/netcheck > /dev/null
g root '/opt/netlab/netlab.sh down >/dev/null 2>&1; /opt/netlab/netlab.sh up >/dev/null' > /dev/null || bad "netlab up"
N=/opt/netlab/netlab.sh
P="python3 /home/agent/lab/probe.py --dns data.lab.test --http http://data.lab.test:8081/dict.txt"
P+=" --http http://other.lab.test:8081/leak --http http://10.77.1.20:8081/leak-ip --tcp 10.0.2.100:8080"
for m in base none proxy; do
  extra=""; [ $m = proxy ] && extra="--proxy http://10.77.2.1:8888"
  o=$(g root "timeout 60 $N run $m $P $extra --expect /home/agent/lab/netcheck/expect-$m.json")
  if grep -q 'EXPECT OK' <<< "$o"; then ok "probe mode=$m: $(grep -o 'EXPECT OK.*' <<< "$o")"
  else bad "probe mode=$m" "$({ grep -E 'EXPECT' <<< "$o" || tail -n 2 <<< "$o"; } | tr '\n' ' ' | cut -c1-200)"; fi
done
o=$(g root "$N run none python3 /home/agent/lab/probe.py --tcp 10.0.2.100:8080 | grep tcp:")
expect "labnone: inference unreachable (ENETUNREACH)" 'DENIED +tcp:10.0.2.100:8080 +unreachable \(ENETUNREACH\)' "$o"
o=$(g root "$N run proxy curl -sS -m5 http://10.77.1.10:8081/dict.txt")
expect "labexec: direct to the ALLOWED host's IP also blocked" 'Failed to connect|Could not connect' "$o"
o=$(g root "$N run base env http_proxy=http://10.77.2.1:8888 curl -sS -m5 -o /dev/null -w '%{http_code}' http://other.lab.test:8081/x")
expect "base: with http_proxy the proxy answers 403" '^403$' "$o"
o=$(g root "$N run proxy cat /etc/resolv.conf /etc/hosts")
expect_not "labexec: no nameserver and no lab names in its /etc" 'nameserver|data\.lab\.test|other\.lab\.test' "$o"
o=$(g agent 'touch /opt/netlab/x 2>&1; ls -ld /opt/netlab')
expect "agent cannot modify /opt/netlab (root-owned)" 'Permission denied' "$o"
g root "$N down" > /dev/null
clean "final"
finish
