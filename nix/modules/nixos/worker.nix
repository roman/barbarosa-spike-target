inputs:
{ pkgs, ... }:

{
  imports = [ "${inputs.nixos-lima}/lima.nix" ];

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
