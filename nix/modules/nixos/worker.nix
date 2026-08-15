_inputs:
{ pkgs, lib, ... }:

# What makes a machine a barbarosa worker, independent of where it runs. The
# platform contributes disk layout and boot: nixos-lima's guest module under
# Lima, nixpkgs' digital-ocean-image.nix under the `do` format.

{
  environment.systemPackages = with pkgs; [
    claude-code
    git
    jq
    ripgrep
  ];

  # claude-code is unfree, and this module is what pulls it in, so the predicate
  # permitting it belongs beside the list rather than in every image built from
  # this module.
  nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "claude-code" ];

  # Both workers are 25.11. Left unset, the DigitalOcean image takes whichever
  # release nixpkgs is currently on and the two drift apart on the next bump.
  system.stateVersion = "25.11";

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
}
