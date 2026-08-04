inputs:
{ pkgs, lib }:

let
  spike-window = import ../spike-window inputs { inherit pkgs lib; };
in
pkgs.writeShellApplication {
  name = "spike-weekly";

  runtimeInputs = with pkgs; [
    coreutils
    jq
  ];

  # Named for the same reason spike-settle names it: installed as its own store
  # path, this script has no sibling to discover, and an unresolved poller would
  # record a window error on every row of a series meant to run for weeks.
  text = ''
    export SPIKE_WINDOW='${spike-window}/bin/spike-window'

    ${builtins.readFile ../../../scripts/spike-weekly.sh}
  '';

  meta = {
    description = "Pair the rate windows with the ledger's cumulative spend, for differencing over days";
    platforms = lib.platforms.linux;
  };
}
