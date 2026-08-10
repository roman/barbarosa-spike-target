_inputs:
{ pkgs, lib }:

pkgs.writeShellApplication {
  name = "spike-account";

  runtimeInputs = with pkgs; [
    coreutils
    jq
    util-linux
  ];

  text = builtins.readFile ../../../scripts/spike-account.sh;

  meta = {
    description = "Record what happened while nobody was watching: when a job started, why it stopped, whether it left commits";
    platforms = lib.platforms.linux;
  };
}
