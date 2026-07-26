inputs:
{ pkgs, ... }:

{
  # limactl and qemu are here to inspect and clean up the workers by hand:
  # `limactl list`, `limactl delete <name>`, `limactl shell <name>`.
  packages = [
    (import ../lib/lima.nix inputs { inherit pkgs; })
    pkgs.jq
    pkgs.nil
    pkgs.qemu
  ];

  git-hooks.hooks = {
    deadnix = {
      enable = true;
      settings.edit = true;
    };
    nixfmt-rfc-style.enable = true;
    shellcheck = {
      enable = true;
      files = "\\.sh$";
    };
  };
}
