_inputs:
{ pkgs, lib }:

pkgs.writeShellApplication {
  name = "spike-window";

  runtimeInputs = with pkgs; [
    coreutils
    curl
    jq
  ];

  text = builtins.readFile ../../../scripts/spike-window.sh;

  meta = {
    description = "Read how much of the subscription's rate windows is spent";
    platforms = lib.platforms.linux;
  };
}
