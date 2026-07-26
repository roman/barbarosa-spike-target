_inputs:
{ pkgs, lib }:

pkgs.writeShellApplication {
  name = "spike-run";

  # `claude` is deliberately absent: the spikes measure whichever Claude Code
  # is on PATH, and pinning one here would silently diverge from the version
  # the numbers were recorded against.
  runtimeInputs = with pkgs; [
    coreutils
    findutils
    jq
    util-linux
  ];

  text = builtins.readFile ../../../scripts/spike-run.sh;

  meta = {
    description = "Capture token burn and wall time for one headless claude -p run";
    platforms = lib.platforms.linux;
  };
}
