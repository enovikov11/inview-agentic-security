# Guest VM for the lab: NixOS booted by qemu-system-x86_64 + KVM (nixpkgs qemu-vm.nix, direct kernel boot).
#
# Isolation decisions (see _meta/scripts/vm-start.sh for the per-instance part of the QEMU command line):
#   * No shared directories at all: no 9p/virtiofs share of the container's /nix/store, /work, xchg or certs.
#   * /nix/store = read-only erofs image packed from this system's closure by the runner (useNixStoreImage).
#   * Writable state = one per-instance qcow2 root disk; deleting it resets the guest (_meta/scripts/vm-reset.sh).
#   * Network = ONE restricted slirp netdev: only the SSH hostfwd (127.0.0.1 in the container) and a guestfwd
#     10.0.2.100:8080 -> 127.0.0.1:$LAB_RELAY_PORT (filtering relay in the container). Everything else
#     (10.0.2.2 = container loopback, DNS 10.0.2.3, internet) is dropped by QEMU, not by the guest.
#   * No passwords or keys in the image: the lab SSH *public* key arrives at boot via QEMU fw_cfg.
{ config, lib, pkgs, modulesPath, ... }:
let
  # gcc that finds libseccomp by itself: `gcc x.c -lseccomp` works even under `env -i` or in a sandbox
  # with a scrubbed environment (NixOS does not expose headers/libs globally).
  gccLab = pkgs.gcc.override {
    nixSupport = {
      cc-cflags = [ "-isystem ${pkgs.libseccomp.dev}/include" ];
      cc-ldflags = [ "-L${pkgs.libseccomp.lib}/lib" ];   # ld-wrapper adds the matching RUNPATH itself
    };
  };

  # Offline OCI image for rootless Podman demos. Loaded with `podman load -i /etc/lab/images/labbox.tar`,
  # it appears as localhost/labbox:latest.
  labbox = pkgs.dockerTools.buildLayeredImage {
    name = "labbox";
    tag = "latest";
    compressor = "none";
    contents = with pkgs; [
      dockerTools.binSh dockerTools.usrBinEnv dockerTools.fakeNss
      bashInteractive coreutils findutils gnugrep gnused diffutils python3 gcc gnumake
    ];
    extraCommands = "mkdir -p -m 1777 tmp";
    config = {
      Cmd = [ "/bin/bash" ];
      Env = [ "PATH=/bin:/usr/bin" ];
      WorkingDir = "/tmp";
    };
  };

  # QEMU guestfwd target. `cmd:` spawns one netcat per guest connection, so the relay may start after the VM
  # and every HTTP request gets its own TCP connection. Measured with `-tcp:127.0.0.1:PORT` instead (QEMU 11.1):
  # QEMU refuses to start if nothing listens ("Could not open guest forwarding device"), and with a server up
  # only the FIRST guest request is answered, later ones time out (one chardev = one connection, no reconnect).
  guestfwdCmd = "${pkgs.netcat-openbsd}/bin/nc 127.0.0.1 \${LAB_RELAY_PORT:?}";
in
{
  imports = [ (modulesPath + "/virtualisation/qemu-vm.nix") ];

  system.stateVersion = "26.11";
  networking.hostName = "labguest";

  # ---------------------------------------------------------------- VM hardware / QEMU
  virtualisation = {
    memorySize = 8192;            # overridden at runtime by _meta/scripts/vm-start.sh (-m $LAB_VM_MEM)
    cores = 8;                    # overridden at runtime by _meta/scripts/vm-start.sh (-smp $LAB_VM_CPUS)
    diskSize = 20480;             # sparse qcow2 root disk (MiB), created on first start of an instance
    graphics = false;             # serial console only; vm-start.sh redirects it to a log file
    mountHostNixStore = false;    # never share the container's /nix/store with the guest
    useNixStoreImage = true;      # the guest store is a read-only erofs image of its own closure
    writableStore = false;
    sharedDirectories = lib.mkForce { };   # drop the module's default 9p shares (xchg, shared)
    qemu = {
      forceAccel = true;          # KVM or fail; never fall back to TCG silently
      guestAgent.enable = false;
      enableSharedMemory = false; # memfd share=on is only for virtiofs; also lets -m be overridden at runtime
      options = [ "-cpu host" ];  # last -cpu wins over the runner's default "-cpu max"
      # Replace the module's default (unrestricted) user network. Shell variables are expanded by the runner.
      networkingOptions = lib.mkForce [
        ''-netdev "user,id=n0,restrict=on,hostfwd=tcp:127.0.0.1:''${LAB_VM_SSH_PORT:?}-:22,guestfwd=tcp:10.0.2.100:8080-cmd:${guestfwdCmd}"''
        "-device virtio-net-pci,netdev=n0"
      ];
    };
  };

  # Static addressing inside slirp's 10.0.2.0/24. The default route is kept on purpose: blocking is done by
  # QEMU (restrict=on) outside the guest, so even guest root cannot route around it.
  networking.useDHCP = false;
  networking.interfaces.eth0.ipv4.addresses = [ { address = "10.0.2.15"; prefixLength = 24; } ];
  networking.defaultGateway = { address = "10.0.2.2"; interface = "eth0"; };
  networking.nameservers = [ "10.0.2.3" ];   # slirp DNS; unreachable under restrict=on (that is the point)
  networking.firewall.enable = false;        # clean baseline for the nftables/proxy experiments

  # ---------------------------------------------------------------- users
  users.mutableUsers = false;
  users.allowNoPasswordLogin = true;   # login only with the lab key delivered at boot
  users.users.root.hashedPassword = "!";
  users.users.agent = {
    isNormalUser = true;
    uid = 1000;
    home = "/home/agent";
    hashedPassword = "!";
    extraGroups = [ ];               # NOT wheel
    subUidRanges = [ { startUid = 100000; count = 65536; } ];
    subGidRanges = [ { startGid = 100000; count = 65536; } ];
    linger = true;                   # user manager (rootless podman) is available without a login
  };
  systemd.tmpfiles.rules = [ "d /home/agent/work 0755 agent users -" ];

  # ---------------------------------------------------------------- SSH control channel
  services.openssh = {
    enable = true;
    hostKeys = [ { type = "ed25519"; path = "/etc/ssh/ssh_host_ed25519_key"; } ];
    authorizedKeysInHomedir = false;               # users cannot add their own keys
    authorizedKeysFiles = [ "/run/lab-ssh/%u" ];   # written at boot by lab-ssh-key.service
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
  };

  boot.kernelModules = [ "qemu_fw_cfg" ];
  systemd.services.lab-ssh-key = {
    description = "Install the lab SSH public key delivered via QEMU fw_cfg (opt/lab/ssh_pubkey)";
    wantedBy = [ "multi-user.target" ];
    before = [ "sshd.service" ];
    after = [ "systemd-modules-load.service" ];
    path = [ pkgs.openssh pkgs.coreutils pkgs.kmod ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      src=/sys/firmware/qemu_fw_cfg/by_name/opt/lab/ssh_pubkey/raw
      modprobe qemu_fw_cfg || true
      for _ in $(seq 1 50); do [ -r "$src" ] && break; sleep 0.1; done
      if [ ! -r "$src" ]; then
        echo "fw_cfg entry opt/lab/ssh_pubkey is missing: SSH login is impossible" >&2
        exit 1
      fi
      tmp=$(mktemp)
      head -c 4096 "$src" > "$tmp"
      ssh-keygen -l -f "$tmp"          # accept only a valid public key
      install -d -m 0755 -o root -g root /run/lab-ssh
      for u in root agent; do install -m 0644 -o root -g root "$tmp" "/run/lab-ssh/$u"; done
      rm -f "$tmp"
    '';
  };

  # ---------------------------------------------------------------- containers
  virtualisation.podman.enable = true;
  environment.etc."lab/images/labbox.tar".source = labbox;

  # ---------------------------------------------------------------- tools (the guest is offline by design)
  environment.systemPackages = with pkgs; [
    gccLab gnumake binutils python3 strace ltrace libseccomp
    util-linux iproute2 nftables iptables procps psmisc lsof
    curl jq git file tree socat netcat-openbsd dig bubblewrap libcap
    tinyproxy squid man-pages
    pi-coding-agent              # the real coding agent of sections 2-3 (lecturer's choice)
    goose-cli codex opencode     # evaluated alternatives
    pciutils kmod                # lspci / lsmod for slide 2-4
  ];

  environment.etc."lab/guest-info".text = ''
    Lab guest VM (NixOS ${config.system.nixos.release}), built from nix/guest.nix.
    Inference: http://10.0.2.100:8080/v1 (QEMU guestfwd -> filtering relay in the container).
    Rootless podman image: podman load -i /etc/lab/images/labbox.tar  ->  localhost/labbox:latest
  '';

  # man pages (unshare(1), seccomp(2), namespaces(7)...) are useful live; the rest is trimmed.
  documentation.man.enable = true;
  documentation.dev.enable = true;
  documentation.doc.enable = false;
  documentation.info.enable = false;
  documentation.nixos.enable = false;

  # Host-side (container) tools for _meta/scripts/vm-*.sh, so they also work outside `nix develop`.
  # Built by _meta/scripts/vm-build.sh into $LAB_VM_DIR/tools; not part of the guest.
  system.build.labHostTools = pkgs.buildEnv {
    name = "lab-vm-host-tools";
    paths = with pkgs; [ openssh socat util-linux config.virtualisation.qemu.package netcat-openbsd ];
  };

  # Smaller, faster guest: no Nix inside (offline, read-only store), no desktop services.
  nix.enable = false;
  services.udisks2.enable = false;
}
