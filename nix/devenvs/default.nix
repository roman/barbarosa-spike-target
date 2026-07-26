_inputs:
{ pkgs, ... }:

{
  packages = with pkgs; [
    jq
    nil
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
