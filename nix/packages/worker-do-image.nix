inputs:
{ pkgs, lib }:

# Provisional: built to answer whether the Lima worker's configuration reaches
# DigitalOcean unchanged. It does, apart from the Lima guest module, which is
# why this reaches past worker.nix to the part of it that is not Lima-specific
# rather than importing it.
#
# If SPK13 lands, the two images should share one module and differ only in
# format. Splitting that out before the shape is known would be guessing.
let
  guestPkgs = import inputs.nixpkgs {
    inherit (pkgs.stdenv.hostPlatform) system;
    config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "claude-code" ];
  };

  img = inputs.nixos-generators.nixosGenerate {
    pkgs = guestPkgs;
    # Produces a gzipped qcow2, which is the shape DigitalOcean accepts for a
    # custom image.
    format = "do";
    specialArgs = { inherit inputs; };
    modules = [
      (
        { pkgs, ... }:
        {
          environment.systemPackages = with pkgs; [
            claude-code
            git
            jq
            ripgrep
          ];

          nix.settings.experimental-features = [
            "nix-command"
            "flakes"
          ];
        }
      )
    ];
  };
in
lib.addMetaAttrs {
  description = "Gzipped qcow2 NixOS image for a DigitalOcean worker droplet";
  platforms = lib.platforms.linux;
} img
