# Tools needed in the OUTER container (lecturer's terminal). The guest VM has its own set (_meta/nix/guest.nix).
{ pkgs, llamaCpp }:
pkgs.mkShell {
  packages = with pkgs; [
    # inference
    llamaCpp
    uv
    python3
    # VM control plane
    qemu_kvm
    openssh
    socat
    # general CLI (the base nixos/nix image lacks most of these)
    coreutils gnused gnugrep gawk findutils diffutils which procps util-linux iproute2
    curl jq git gnumake gcc file less
  ];
  shellHook = ''
    export PATH="$PATH:/usr/bin"          # /usr/bin/nvidia-smi comes from NVIDIA CDI
    # Source lab.env from the working tree (the flake's store copy is not materialized with lazy trees).
    # LAB_META is preset by _meta/common/demo.sh (slide scripts may run from any cwd).
    _root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
    if [ -n "''${LAB_META:-}" ] && [ -f "$LAB_META/common/lab.env" ]; then . "$LAB_META/common/lab.env"; export LAB_DEVSHELL=1
    elif [ -f "$_root/_meta/common/lab.env" ]; then . "$_root/_meta/common/lab.env"; export LAB_DEVSHELL=1
    else echo "devShell: run 'nix develop ./_meta' from the repo root (/work/repo) to load _meta/common/lab.env" >&2; fi
    unset _root
  '';
}
