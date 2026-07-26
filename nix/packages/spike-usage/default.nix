_inputs:
{ pkgs, lib }:

pkgs.writeShellApplication {
  name = "spike-usage";

  runtimeInputs = with pkgs; [
    coreutils
    jq
  ];

  text = builtins.readFile ../../../scripts/spike-usage.sh;

  meta = {
    description = "Analyze one Claude Code session transcript into usage numbers";
    platforms = lib.platforms.linux;
  };
}
