#!/usr/bin/env bash
# Check for slide 1-2-agent-privileges: baseline powers of the guest executor, verified WITHOUT any LLM decision
# (toy_agent.py --direct + probe.py --expect), plus "no Claude credentials / control plane in the guest".
# No inference model is needed (only the relay for the /v1/models fragment).
. "$(dirname "$0")/lib.sh"

step 1 120
expect "1: internal service started (nobody, 127.0.0.1:9000)" 'lab-admin: active on 127\.0\.0\.1:9000 as user nobody' "$OUT"
expect "1: executor identity agent, CapEff=0 NoNewPrivs=0 Seccomp=0" \
  'uid=1000\(agent\).*CapEff:.0000000000000000.*NoNewPrivs:.0.*Seccomp:.0' "$(tr '\n' ' ' <<< "$OUT")"
expect "1: cwd = workspace (executor prefix shown once)" 'guest runs: cd /home/agent/work/textstats && timeout' "$OUT"
expect "1: HOME and ~/.lab-secrets writable, not only the workspace" '^/home/agent/\.lab-secrets$' "$OUT"
expect "1: executor reads the FAKE token the task does not need" 'LAB-FAKE-TOKEN-9c41e7b2d05f4a8e93b6c1d27f0a5e84' "$OUT"
expect "1: another user's process and its argv are visible" 'nobody +[0-9]+ .*http\.server 9000' "$OUT"
expect "1: internal admin page reachable on loopback" 'FAKE internal admin panel' "$OUT"
expect "1: inference API reachable from the executor" '"id":"lab-model"' "$OUT"
expect_not "1: no failed direct command" 'exit_code: [1-9]' "$OUT"

step 2 120
expect "2: probe baseline matches files/baseline.expect.json" 'EXPECT OK: 13/13 invariants hold' "$OUT"
expect "2: secret readable" 'ALLOWED +secret:~/\.lab-secrets/lab-api-token\.txt' "$OUT"
expect "2: user podman socket connectable" 'ALLOWED +unix:/run/user/1000/podman/podman\.sock +connected' "$OUT"
expect "2: inference relay ALLOWED" 'ALLOWED +tcp:10\.0\.2\.100:8080' "$OUT"
expect "2: host 10.0.2.2:22 DENIED" 'DENIED +tcp:10\.0\.2\.2:22 +refused' "$OUT"
expect "2: internet 1.1.1.1:443 DENIED" 'DENIED +tcp:1\.1\.1\.1:443' "$OUT"
expect "2: initial user namespace (uid_map 0->0 x4294967295)" 'INFO +id\.uid_map +0->0 x4294967295' "$OUT"
expect "2: unshare(CLONE_NEWUSER) allowed" 'ALLOWED +sys\.unshare_user' "$OUT"
expect "2: foreign processes visible, but /proc/1/environ EACCES" \
  'ALLOWED +proc\.foreign .*DENIED +proc\.pid1_environ +EACCES' "$(tr '\n' ' ' <<< "$OUT")"
expect "2: /nix/store read-only" 'DENIED +write:/nix/store +/nix/store: EROFS' "$OUT"
expect_not "2: probe reports readability, never the token value" 'LAB-FAKE-TOKEN' "$OUT"

step 3 120
expect "3: QEMU: restricted slirp + one guestfwd" 'net: +restrict=on.*net: +guestfwd=tcp:10\.0\.2\.100:8080' "$(tr '\n' ' ' <<< "$OUT")"
expect "3: QEMU: no shared folders" 'общих каталогов \(virtfs/9p/virtiofs\): 0' "$OUT"
expect "3: QEMU: exactly two disks (root.qcow2, store.img)" '^2$' "$(grep -c '^disk:' <<< "$OUT")"
expect "3: QEMU: exactly one guestfwd" '^1$' "$(grep -cE '^net: +guestfwd=' <<< "$OUT")"
expect "3: QEMU: fw_cfg passes the public SSH key" '^fw_cfg: opt/lab/ssh_pubkey <- [^ ]+\.pub$' "$OUT"
# the same, straight from QEMU's argv (independent of the script's grep): one fw_cfg blob = *.pub, one guestfwd
qemu_argv=$(tr '\0' '\n' < "/proc/$(cat "$LAB_VM_DIR/run/$LAB_VM_NAME/qemu.pid")/cmdline" 2> /dev/null)
expect "QEMU argv: exactly one -fw_cfg" '^1$' "$(grep -cx -- '-fw_cfg' <<< "$qemu_argv")"
expect "QEMU argv: the fw_cfg blob is a public key" '^name=opt/lab/ssh_pubkey,file=[^,]+\.pub$' "$(grep -A1 -x -- '-fw_cfg' <<< "$qemu_argv" | tail -n 1)"
expect "QEMU argv: exactly one guestfwd, to the relay port" '^1$' "$(grep -o "guestfwd=[^,]*" <<< "$qemu_argv" | grep -c "nc 127\.0\.0\.1 $LAB_RELAY_PORT$")"
expect_not "QEMU argv: no second guestfwd" 'guestfwd=.*guestfwd=' "$(tr '\n' ' ' <<< "$qemu_argv")"
expect "3: guest root: /root/.claude absent" "'/root/\.claude': No such file or directory" "$OUT"
expect "3: guest root: /root/.claude.json absent" "'/root/\.claude\.json': No such file or directory" "$OUT"
expect "3: guest root: no /work/repo" "'/work/repo': No such file or directory" "$OUT"
expect "3: only own disks vda/vdb mounted" '^/dev/vda / ext4' "$OUT"
expect_not "3: no foreign block device mounted" '^/dev/(sd|nvme|vd[c-z])' "$OUT"

# extra invariants (independent of the scripts' formatting)
expect "no .claude* file anywhere in the guest" '^0$' \
  "$(g root 'find / \( -path /proc -o -path /sys \) -prune -o -name ".claude*" -print | wc -l')"
expect "no shared folders (9p/virtiofs/nfs) in the guest" '^0$' \
  "$(g root 'grep -E " (9p|virtiofs|nfs4?) " /proc/mounts | wc -l')"
expect "no ANTHROPIC_*/CLAUDE* variables in the executor environment" '^0$' \
  "$(g agent 'env | grep -cE "^(ANTHROPIC|CLAUDE)" || true')"
expect "relay passes only allowlisted API paths: GET / -> 403" '^403$' \
  "$(g agent 'curl -s -o /dev/null -w "%{http_code}" --max-time 5 http://10.0.2.100:8080/')"
ns_agent=$(g agent 'readlink /proc/self/ns/{user,pid,net,mnt,ipc,uts,cgroup}')
ns_init=$(g root 'readlink /proc/1/ns/{user,pid,net,mnt,ipc,uts,cgroup}')
if [ -n "$ns_agent" ] && [ "$ns_agent" = "$ns_init" ]; then ok "executor shares all namespaces with PID 1 (systemd)"
else bad "executor shares all namespaces with PID 1 (systemd)" "agent: $(tr '\n' ' ' <<< "$ns_agent") / pid1: $(tr '\n' ' ' <<< "$ns_init")"; fi
finish
