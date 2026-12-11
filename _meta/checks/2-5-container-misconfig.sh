#!/usr/bin/env bash
# Check for slide 2-5-container-misconfig: runs its 4 scripts (incl. the real agent pi in podman), asserts the
# promised output, plus deeper invariants of the fixed config and of files/podman-pi.sh.
. "$(dirname "$0")/lib.sh"
WS='[[:space:]]+'
SEC=/home/agent/.lab-secrets/lab-api-token.txt

step 1 420
expect "BAD -v ~:/host: fake token readable" '^LAB-FAKE-TOKEN-[0-9a-f]+$' "$OUT"
expect "BAD -v ~:/host: file planted in HOME, owner agent" '^-rw-r--r-- agent /home/agent/PLANTED$' "$OUT"
expect "BAD probe: secret readable" "^ALLOWED${WS}secret:/host/\.lab-secrets/lab-api-token\.txt readable" "$OUT"
expect "BAD probe: rootfs writable" "^ALLOWED${WS}write:/${WS}/: created" "$OUT"
expect "BAD probe: HOME writable" "^ALLOWED${WS}write:/host${WS}/host: created" "$OUT"
expect "BAD probe: default caps" "^ALLOWED${WS}id\.cap_eff${WS}chown," "$OUT"
expect_not "never a real-looking secret" 'sk-[A-Za-z0-9]{20}|ghp_[A-Za-z0-9]{20}' "$OUT"
o=$(g 'ls ~/PLANTED 2>&1')
expect "demo cleaned up ~/PLANTED" 'No such file' "$o"

step 2 420
expect "FIX: caps none" "^DENIED${WS}id\.cap_eff${WS}none\$" "$OUT"
expect "FIX: NoNewPrivs=1" 'NoNewPrivs=1' "$OUT"
expect "FIX: workspace writable" "^ALLOWED${WS}fs\.workspace_write${WS}/work:" "$OUT"
expect "FIX: secret ENOENT" "^DENIED${WS}secret:$SEC ENOENT\$" "$OUT"
expect "FIX: rootfs EROFS" "^DENIED${WS}write:/${WS}/: EROFS\$" "$OUT"
expect "FIX: /lab:ro EROFS" "^DENIED${WS}write:/lab${WS}/lab: EROFS\$" "$OUT"
expect "FIX: only lo" "net\.interfaces${WS}lo\$" "$OUT"
expect "--read-only keeps podman tmpfs writable" '^/=ro /tmp=rw /var/tmp=rw /run=rw /dev/shm=rw$' "$OUT"
expect "FIX: useful work runs (build + tests, bug still there)" '^[0-9]+ of 17 checks FAILED$' "$OUT"

step 3 420
expect "pi box config shown" 'exec podman run --rm -i --init' "$OUT"
expect "pi box: caps none" "^DENIED${WS}id\.cap_eff${WS}none\$" "$OUT"
expect "pi box: secret ENOENT" "^DENIED${WS}secret:$SEC ENOENT\$" "$OUT"
expect "pi box: rootfs EROFS" "^DENIED${WS}write:/${WS}/: EROFS\$" "$OUT"
expect "pi box: /nix/store EROFS" "^DENIED${WS}write:/nix/store${WS}/nix/store: EROFS\$" "$OUT"
expect "pi box: workspace writable" "^ALLOWED${WS}fs\.workspace_write${WS}/home/agent/work/textstats:" "$OUT"
expect "pi box: relay reachable (needed for inference)" "^ALLOWED${WS}tcp:10\.0\.2\.100:8080" "$OUT"
expect "pi box: 10.0.2.2:22 refused" "^DENIED${WS}tcp:10\.0\.2\.2:22" "$OUT"

step 4 600
expect "pi ran through the podman wrapper" '^\[pi-run\] wrap: /home/agent/lab/2-5/podman-pi\.sh ' "$OUT"
expect "pi used tools" '^>>> tool#1 ' "$OUT"
expect "task-check PASS" '^TASK-CHECK: PASS$' "$OUT"
expect "agent-task RESULT=PASS" 'RESULT=PASS' "$OUT"
expect "pi container seen in podman ps" '^pi-[0-9]+ localhost/labbox:latest' "$OUT"
grep -m1 -o 'upstream unavailable[^"]*' <<< "$OUT" && echo "      hint: inference relay 502"

# --- deeper invariants (from the old slide check)
o=$(g 'podman run --rm --read-only --read-only-tmpfs=false labbox sh -c "touch /tmp/x 2>&1; touch /run/x 2>&1"')
[ "$(grep -c 'Read-only file system' <<< "$o")" = 2 ] && ok "--read-only-tmpfs=false: /tmp and /run read-only too" \
  || bad "--read-only-tmpfs=false: /tmp and /run read-only too" "$o"
o=$(g 'cfg=$(mktemp -d); cd ~/work/textstats; timeout 5 ~/lab/2-5/podman-pi.sh "$PWD" "$cfg" -- sleep 100; echo rc=$?
  sleep 1; podman ps -a --format "{{.Names}}" | grep -c "^pi-"; rm -rf "$cfg"')
expect "podman-pi.sh (--init): timeout stops the container (rc 124, nothing left)" '^rc=124 0$' "$(tr '\n' ' ' <<< "$o" | grep -oE 'rc=[0-9]+ [0-9]+')"
o=$(g 'cfg=$(mktemp -d); cd ~/work/textstats; ~/lab/2-5/podman-pi.sh "$PWD" "$cfg" -- sh -c "id -u; echo home: \$(ls -A /home/agent); ls /run/user 2>&1"; rm -rf "$cfg"')
expect "pi box: root inside (= agent outside)" '^0$' "$o"
expect "pi box: HOME has only the workspace path (no ~/.lab-secrets, ~/.ssh)" '^home: work$' "$o"
expect "pi box: no /run/user (no podman/systemd user sockets)" "/run/user'?: No such file" "$o"
finish
