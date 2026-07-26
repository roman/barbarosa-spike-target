inputs:
{ pkgs, lib }:

let
  spike-window = import ../spike-window inputs { inherit pkgs lib; };
in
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

  # The poller is named rather than left to sibling-file discovery. This script
  # is installed as its own store path, where no sibling exists, and an
  # unresolved poller costs every window reading without costing the run — so
  # it would go missing in exactly the runs it was added to measure.
  text = ''
    export SPIKE_WINDOW='${spike-window}/bin/spike-window'

    ${builtins.readFile ../../../scripts/spike-run.sh}
  '';

  meta = {
    description = "Capture token burn and wall time for one headless claude -p run";
    platforms = lib.platforms.linux;
  };
}
