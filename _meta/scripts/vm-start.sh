#!/usr/bin/env bash
# Start guest instance $LAB_VM_NAME in the background (QEMU/KVM) and wait until SSH answers.
# Prints the boot time. Several instances may run at once with different LAB_VM_NAME/LAB_VM_SSH_PORT.
# Usage: [LAB_VM_NAME=lab] [LAB_VM_SSH_PORT=2222] [LAB_VM_MEM=8192] [LAB_VM_CPUS=8] [PREP_TIMEOUT=900] [BOOT_TIMEOUT=180] \
#          _meta/scripts/vm-start.sh
# PREP_TIMEOUT: packing the erofs /nix/store image (10-20 s alone, minutes when many instances pack at once);
# BOOT_TIMEOUT: from QEMU start to SSH. On timeout or Ctrl-C the whole runner process group (packer, QEMU) is killed.
set -euo pipefail
VM_IGNORE_SAVED_PORT=1      # a fresh start uses LAB_VM_SSH_PORT from the environment
. "$(dirname "$0")/vm-lib.sh"
BOOT_TIMEOUT=${BOOT_TIMEOUT:-180}
PREP_TIMEOUT=${PREP_TIMEOUT:-900}

if pid=$(vm_pid); then
  echo "VM '$LAB_VM_NAME' is already running: pid $pid, ssh 127.0.0.1:$(cat "$VM_RUN/ssh_port")"
  exit 0
fi
[ -x "$VM_RESULT/bin/run-labguest-vm" ] || "$LAB_SCRIPTS/vm-build.sh"
"$LAB_SCRIPTS/vm-keys.sh" > /dev/null
if port_busy "$LAB_VM_SSH_PORT"; then
  echo "127.0.0.1:$LAB_VM_SSH_PORT is already in use: choose another LAB_VM_SSH_PORT" >&2
  exit 1
fi

mkdir -p "$VM_RUN"
# a packer left over from an interrupted start of THIS instance would write the same store.img
pkill -f -- "$VM_RUN/store.img" 2>/dev/null && sleep 1 || true
rm -f "$VM_PIDFILE" "$VM_QMP"
[ -f "$VM_SERIAL" ] && mv -f "$VM_SERIAL" "$VM_SERIAL.prev"
echo "$LAB_VM_SSH_PORT" > "$VM_RUN/ssh_port"
[ -e "$VM_DISK" ] && fresh="no (existing root.qcow2)" || fresh="yes (new root.qcow2)"

# Per-instance part of the QEMU command line (the rest, incl. the restricted network, is in _meta/nix/guest.nix).
qemu_args=(
  -m "$LAB_VM_MEM" -smp "$LAB_VM_CPUS"                    # override the defaults baked into the runner
  -pidfile "$VM_PIDFILE"
  -fw_cfg "name=opt/lab/ssh_pubkey,file=$VM_KEY.pub"      # public key only; see lab-ssh-key.service
  -chardev "file,id=serial0,path=$VM_SERIAL" -serial chardev:serial0
  -monitor none
  -qmp "unix:$VM_QMP,server=on,wait=off"
)

now_ms() { echo $(( $(date +%s%N) / 1000000 )); }
t0=$(now_ms)
# QEMU (and the per-connection guestfwd helper it spawns) get a minimal environment, not ours.
setsid env -i \
  PATH=/usr/bin:/bin HOME="$VM_RUN" TMPDIR="$VM_RUN" USE_TMPDIR=1 NIX_DISK_IMAGE="$VM_DISK" \
  LAB_VM_SSH_PORT="$LAB_VM_SSH_PORT" LAB_RELAY_PORT="$LAB_RELAY_PORT" \
  "$VM_RESULT/bin/run-labguest-vm" "${qemu_args[@]}" > "$VM_QEMU_LOG" 2>&1 < /dev/null &
runner=$!    # setsid: the runner leads its own process group (packer + QEMU are in it)
stop_group() { kill -TERM -- "-$runner" 2>/dev/null || true; sleep 2; kill -KILL -- "-$runner" 2>/dev/null || true; }
trap 'echo "interrupted: stopping VM start" >&2; stop_group; exit 130' INT TERM

t_qemu=
while :; do
  now=$(now_ms)
  if ! kill -0 "$runner" 2>/dev/null; then
    echo "QEMU exited during boot. Last lines of $VM_QEMU_LOG:" >&2
    tail -n 20 "$VM_QEMU_LOG" >&2
    exit 1
  fi
  if [ -z "$t_qemu" ] && [ -s "$VM_PIDFILE" ]; then t_qemu=$now; fi
  if [ -n "$t_qemu" ] && vm_ssh_ok; then break; fi
  if [ -z "$t_qemu" ] && (( now - t0 > PREP_TIMEOUT * 1000 )); then
    echo "store image not ready within ${PREP_TIMEOUT}s (PREP_TIMEOUT); see $VM_QEMU_LOG. Stopping." >&2
    stop_group; exit 1
  fi
  if [ -n "$t_qemu" ] && (( now - t_qemu > BOOT_TIMEOUT * 1000 )); then
    echo "SSH did not come up within ${BOOT_TIMEOUT}s of QEMU start; see $VM_SERIAL. Stopping." >&2
    stop_group; exit 1
  fi
  sleep 0.2
done
t_ssh=$(now_ms)
trap - INT TERM

secs() { local d=$(( $2 - $1 )); printf '%d.%d' $(( d / 1000 )) $(( d % 1000 / 100 )); }
prep=$(secs "$t0" "$t_qemu"); boot=$(secs "$t_qemu" "$t_ssh"); total=$(secs "$t0" "$t_ssh")
echo "$(date -Is) prep=${prep}s boot_to_ssh=${boot}s total=${total}s fresh_disk=${fresh%% *}" >> "$VM_RUN/boot-times.log"
cat <<EOF
VM '$LAB_VM_NAME' is up: pid $(cat "$VM_PIDFILE"), ssh 127.0.0.1:$LAB_VM_SSH_PORT, ${LAB_VM_CPUS} vCPU, ${LAB_VM_MEM} MiB
  fresh disk:        $fresh
  store image+disk:  ${prep}s   (erofs /nix/store packed by the runner)
  QEMU start -> SSH: ${boot}s
  total:             ${total}s
  serial log:        $VM_SERIAL
  shell:             LAB_VM_NAME=$LAB_VM_NAME _meta/scripts/vm-ssh.sh [agent|root] [cmd...]
EOF
