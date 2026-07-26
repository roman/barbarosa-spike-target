_inputs:
{ pkgs, lib }:

pkgs.writeShellApplication {
  name = "spike-report";

  runtimeInputs = with pkgs; [
    coreutils
    jq
  ];

  text = builtins.readFile ../../../scripts/spike-report.sh;

  meta = {
    description = "Print a plain-text summary table of a spike ledger";
    platforms = lib.platforms.linux;
  };
}
