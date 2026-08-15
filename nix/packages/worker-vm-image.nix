inputs:
{ pkgs, lib }:

let
  img = inputs.nixos-generators.nixosGenerate {
    inherit (pkgs.stdenv.hostPlatform) system;
    format = "qcow-efi";
    modules = [ (import ../modules/nixos/worker-lima.nix inputs) ];
  };
in
lib.addMetaAttrs {
  description = "qcow2 NixOS image for the barbarosa spike worker VM";
  platforms = lib.platforms.linux;
} img
