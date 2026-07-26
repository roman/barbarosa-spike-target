inputs:
{ pkgs, lib }:

let
  guestPkgs = import inputs.nixpkgs {
    inherit (pkgs.stdenv.hostPlatform) system;
    config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "claude-code" ];
  };

  img = inputs.nixos-generators.nixosGenerate {
    pkgs = guestPkgs;
    format = "qcow-efi";
    specialArgs = { inherit inputs; };
    modules = [ (import ../modules/nixos/worker.nix inputs) ];
  };
in
lib.addMetaAttrs {
  description = "qcow2 NixOS image for the barbarosa spike worker VM";
  platforms = lib.platforms.linux;
} img
