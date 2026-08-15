inputs:
{ pkgs, lib }:

let
  img = inputs.nixos-generators.nixosGenerate {
    inherit (pkgs.stdenv.hostPlatform) system;
    # Produces a gzipped qcow2, which is the shape DigitalOcean accepts for a
    # custom image. The format also brings nixpkgs' digital-ocean-image.nix,
    # which resizes the root disk and fetches the SSH key from the metadata
    # service.
    format = "do";
    modules = [ (import ../modules/nixos/worker-digitalocean.nix inputs) ];
  };
in
lib.addMetaAttrs {
  description = "Gzipped qcow2 NixOS image for a DigitalOcean worker droplet";
  platforms = lib.platforms.linux;
} img
