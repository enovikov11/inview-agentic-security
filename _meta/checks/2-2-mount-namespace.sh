#!/usr/bin/env bash
# Check for slide 2-2 (mount namespace, chroot vs pivot_root): runs the slide scripts + direct invariants.
. "$(dirname "$0")/lib.sh"

step 1 120
n=$(grep -E '^[0-9]+$' <<< "$OUT" | head -n 3 | paste -sd' ')
expect "mntns: same number of mounts inside (copy)" '^([0-9]+) \1 ' "$n "
expect "mntns: propagation shared -> private"   '^shared private$' "$(grep -E '^(shared|private)$' <<< "$OUT" | paste -sd' ')"
expect "mntns: tmpfs hides ~/.lab-secrets inside" '^0$' "$OUT"
expect "mntns: ro bind -> EROFS"                "touch: cannot touch '/home/agent/work/x': Read-only file system" "$OUT"
expect "mntns: outside still writable"          '~/work: запись работает' "$OUT"
expect "mntns: outside secrets still listed"    'lab-api-token.txt' "$(tail -n 5 <<< "$OUT")"

step 2 120
expect "chroot: sandbox root is empty"          "ls / = \[\]" "$OUT"
expect "chroot: escape reaches the real /"      "ls / = \['bin', 'dev', 'etc', 'home'" "$OUT"
expect "chroot: fake secret visible again"      'виден: True$' "$OUT"

step 3 120
expect "pivot_root: minimal root"               '^ls /[[:space:]]+: nix proc tmp work$' "$OUT"
expect "pivot_root: only 4 mounts"              '^4$' "$(grep -c '^  mount ' <<< "$OUT")"
expect "pivot_root: /nix/store read-only"       'mount[[:space:]]+: /nix/store erofs ro' "$OUT"
expect "pivot_root: secret absent"              'фиктивный секрет : ls: cannot access .*No such file or directory' "$OUT"
expect "pivot_root: store write -> EROFS"       "запись /nix/store: touch: cannot touch '/nix/store/x': Read-only file system" "$OUT"
expect "pivot_root: workspace writable"         'запись /work[[:space:]]+: ok$' "$OUT"
expect "pivot_root: chroot escape finds nothing" "ls / = \['nix', 'proc', 'tmp', 'work'\]" "$OUT"
expect_not "pivot_root: secret not visible after escape" 'виден: True' "$OUT"

# --- direct invariants: nothing leaked to the guest's mount table, propagation outside unchanged
U='unshare --user --map-root-user'
expect "direct: no mounts leaked onto ~/work or ~/.lab-secrets" '^0$' "$(g 'findmnt -n ~/work ~/.lab-secrets | wc -l')"
expect "direct: guest / still shared"           '^shared$' "$(g 'findmnt -no PROPAGATION /')"
expect "direct: secrets readable outside"       '^[1-9]' "$(g 'ls -A ~/.lab-secrets | wc -l')"
expect "direct: no residue of the escape"       '^none$' "$(g 'ls ~/work/x 2>/dev/null || echo none')"
finish
