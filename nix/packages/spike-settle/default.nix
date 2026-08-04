inputs:
{ pkgs, lib }:

let
  spike-window = import ../spike-window inputs { inherit pkgs lib; };
in
pkgs.writeShellApplication {
  name = "spike-settle";

  runtimeInputs = with pkgs; [
    coreutils
    jq
  ];

  # Named for the same reason spike-run names it: installed as its own store
  # path, this script has no sibling to discover, and an unresolved poller
  # would turn every reading in the series into a recorded failure.
  text = ''
    export SPIKE_WINDOW='${spike-window}/bin/spike-window'

    ${builtins.readFile ../../../scripts/spike-settle.sh}
  '';

  meta = {
    description = "Poll the subscription's rate windows on an interval and record the series";
    platforms = lib.platforms.linux;
  };
}
