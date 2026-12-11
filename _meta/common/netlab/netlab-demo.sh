# netlab-demo.sh — helpers for the egress slides; source it right after demo.sh:
#     . "$(dirname "$0")/../_meta/common/demo.sh"
#     . "$LAB_COMMON/netlab/netlab-demo.sh"
#
#   netlab_up        install this directory into the guest as /opt/netlab (root-owned: the agent cannot change it),
#                    rebuild the topology from scratch (netlab.sh down; up) and tear it down again when the script
#                    exits (trap EXIT). KEEP_NETLAB=1 leaves it up for manual poking (/opt/netlab/netlab.sh down).
#   netlab_down      tear the topology down (netns, nft table, tinyproxy, services, /etc/hosts restored)
#   gnet 'code'      like `guest root 'code'`, but `netlab ...` in the code means /opt/netlab/netlab.sh
#                    (netlab run base|none|proxy|naive CMD... = run CMD as user agent in that network mode)
# Topology (guest side): see netlab.sh. Nothing here talks to a real external host.

netlab_down() { quiet root '/opt/netlab/netlab.sh down' > /dev/null 2>&1 || true; }
netlab_up() {
  need_vm
  push "$LAB_COMMON/netlab" /opt/netlab root || { echo "ERROR: cannot push netlab into the guest" >&2; exit 1; }
  quiet root '/opt/netlab/netlab.sh down > /dev/null 2>&1; /opt/netlab/netlab.sh up' > /dev/null \
    || { echo "ERROR: netlab up failed (/opt/netlab/netlab.sh up in the guest)" >&2; exit 1; }
  [ "${KEEP_NETLAB:-0}" = 1 ] || trap netlab_down EXIT
}
gnet() {
  _guest_show root "$*"
  "$LAB_SCRIPTS/vm-ssh.sh" root "netlab() { /opt/netlab/netlab.sh \"\$@\"; }; $*" < /dev/null
}
