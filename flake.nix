{
  description = "barbarosa — control plane for unsupervised claude -p workers";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/release-25.11";

    flake-parts.url = "github:hercules-ci/flake-parts";
    flake-parts.inputs.nixpkgs-lib.follows = "nixpkgs";

    nixDir.url = "github:roman/nixDir/v3";
    nixDir.inputs.nixpkgs.follows = "nixpkgs";
    nixDir.inputs.devenv.follows = "devenv";

    devenv.url = "github:cachix/devenv";

    systems.url = "github:nix-systems/default";

    nixos-lima.url = "github:nixos-lima/nixos-lima/v0.0.5";
    nixos-lima.inputs.nixpkgs.follows = "nixpkgs";

    nixos-generators.url = "github:nix-community/nixos-generators";
    nixos-generators.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      systems = import inputs.systems;

      imports = [
        inputs.devenv.flakeModule
        inputs.nixDir.flakeModule
      ];

      nixDir = {
        enable = true;
        root = ./.;
        importWithInputs = true;
      };

      # nixDir produces no checks output, so this one is wired up by hand. It is
      # the only test that needs a booted machine. It runs on Linux alone,
      # because a NixOS VM test needs hardware virtualisation and a darwin
      # builder provides that only when a linux-builder is attached.
      perSystem =
        { config, pkgs, ... }:
        {
          checks = inputs.nixpkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
            worker-host-key = config.packages.worker-host-key-test;
          };
        };
    };
}
