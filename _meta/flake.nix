{
  description = "Root для робота — lab: sandboxing an AI agent (inference, guest VM, experiments)";

  # nixpkgs-unstable 2026-12-08. NOT the host revision: NVIDIA CDI bind-mounts the host glibc store path
  # read-only into /nix/store; pinning the host rev makes Nix try (and fail) to substitute over it. See ENVIRONMENT.md.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/9215894a320ddc5c43b6bae70a5aee66b7fe061a";

  # CUDA builds (llama.cpp) are not on cache.nixos.org (unfree); the NixOS CUDA team cache has them.
  # Key from https://wiki.nixos.org/wiki/CUDA . Scripts pass these via --option (root is a trusted user).
  nixConfig = {
    extra-substituters = [ "https://cache.nixos-cuda.org" ];
    extra-trusted-public-keys = [ "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=" ];
  };

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      # Exactly this config is what cache.nixos-cuda.org builds -> substitutes instead of compiling CUDA.
      pkgsCuda = import nixpkgs { inherit system; config = { allowUnfree = true; cudaSupport = true; }; };
    in {
      # The default inference backend (vLLM 0.35.0, Qwen3.8-27B-FP8) is NOT built here: python3Packages.vllm is marked
      # broken in nixpkgs, so it lives in a uv venv under _meta/cache (SETUP.md 1.3, _meta/scripts/vllm-serve.sh).
      packages.${system} = {
        # Fallback backend (Qwen3-Coder-30B-A3B Q8_0). Fetch with _meta/scripts/nix-fetch-cuda.sh: the CUDA cache is slow per connection.
        llama-cpp-cuda = pkgsCuda.llama-cpp;
        # CPU-only build, same pinned llama.cpp version: "lab-tiny" (Qwen2.5-0.5B) for the unreliable-model demo (slide 4-1),
        # because CPU inference with a fixed seed is reproducible run-to-run (observed), unlike batched GPU serving (vLLM: not, even at T=0).
        llama-cpp-cpu = pkgs.llama-cpp.override { cudaSupport = false; rocmSupport = false; vulkanSupport = false; };
        guest-vm = self.nixosConfigurations.guest.config.system.build.vm;
      };

      nixosConfigurations.guest = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { labRepo = self; };
        modules = [ ./nix/guest.nix ];
      };

      devShells.${system}.default = import ./nix/devshell.nix { inherit pkgs; llamaCpp = pkgsCuda.llama-cpp; };
    };
}
