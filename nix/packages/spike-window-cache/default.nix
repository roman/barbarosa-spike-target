inputs:
{ pkgs, lib }:

let
  spike-window = import ../spike-window inputs { inherit pkgs lib; };
in
pkgs.writeShellApplication {
  name = "spike-window-cache";

  runtimeInputs = with pkgs; [
    coreutils
    jq
    util-linux
  ];

  # Named for the same reason spike-run and spike-settle name it: installed as
  # its own store path, this script has no sibling to discover, and an
  # unresolved poller silently turns every cache miss into a recorded failure.
  text = ''
    export SPIKE_WINDOW='${spike-window}/bin/spike-window'

    ${builtins.readFile ../../../scripts/spike-window-cache.sh}
  '';

  meta = {
    description = "Caching front end for spike-window";
    platforms = lib.platforms.linux;
  };
}
