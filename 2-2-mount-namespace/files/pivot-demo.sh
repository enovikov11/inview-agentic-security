#!/usr/bin/env bash
# pivot-demo.sh -- minimal rootfs via pivot_root; runs in the guest as agent:
#     unshare -r --mount --pid --fork bash ~/lab/2-2/pivot-demo.sh
# New root = tmpfs with only /nix/store (ro bind = the whole NixOS toolchain), /work (rw bind of ~/work), /proc, /tmp.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run via: unshare -r --mount --pid --fork bash $0" >&2; exit 2; }
# store paths of the tools used after the switch (/run/current-system stays in the old root)
PATH=$(for c in ls findmnt sed python3; do dirname "$(readlink -f "$(command -v $c)")"; done | sort -u | paste -sd:)
export PATH
R=$(mktemp -d)
mount -t tmpfs -o size=8m tmpfs "$R"                 # empty new root, private to this mount ns
mkdir -p "$R"/{nix/store,work,proc,tmp,old}
mount --bind -o ro /nix/store "$R/nix/store"         # read-only toolchain
mount --bind "$HOME/work" "$R/work"                  # writable workspace
cp "$(dirname "$0")/chroot-escape.py" "$R/tmp/"
cd "$R"
pivot_root . old                                     # "/" of the WHOLE mount ns := $R, old root -> /old
mount -t proc proc /proc                             # procfs of our pid ns (umount needs it)
umount -l /old                                       # detach the old tree: nothing left to escape to
rmdir /old
cd /

echo "ls /             : $(ls / | paste -sd' ')"
findmnt -rn -o TARGET,FSTYPE,OPTIONS | cut -d, -f1 | sed 's/^/  mount          : /'
echo "фиктивный секрет : $(ls /home/agent/.lab-secrets/lab-api-token.txt 2>&1)"
echo "запись /nix/store: $(touch /nix/store/x 2>&1 || true)"
echo "запись /work     : $(touch /work/.pivot-test && echo ok; rm -f /work/.pivot-test)"
echo "тот же побег через chroot:"
python3 /tmp/chroot-escape.py | tail -n 2 | sed 's/^/  /'
