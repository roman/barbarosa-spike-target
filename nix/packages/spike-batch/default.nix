_inputs:
{ pkgs, lib }:

pkgs.writeShellApplication {
  name = "spike-batch";

  # spike-sandbox is reached through `nix run` on the project rather than named
  # here, so a batch always launches the wrapper from the working tree it was
  # invoked in.
  runtimeInputs = with pkgs; [
    coreutils
    git
    jq
  ];

  text = builtins.readFile ../../../scripts/spike-batch.sh;

  meta = {
    description = "Run one spike task under several labels at once";
    platforms = lib.platforms.linux;
  };
}
