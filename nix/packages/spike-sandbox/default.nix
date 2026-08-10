inputs:
{ pkgs, lib }:

let
  lima = import ../../lib/lima.nix inputs { inherit pkgs; };
  spike-account = import ../spike-account inputs { inherit pkgs lib; };
in
pkgs.writeShellApplication {
  name = "spike-sandbox";

  runtimeInputs = [
    lima
    pkgs.coreutils
    pkgs.findutils
    pkgs.git
    pkgs.gnutar
    pkgs.openssh
    pkgs.qemu
    pkgs.util-linux
  ];

  # Named as a store path for the same reason spike-weekly names its poller:
  # installed on its own, this script has no sibling on PATH to discover, and an
  # unresolved account writer would lose the night rather than the row.
  text = ''
    export SANDBOX_LIMA_YAML='${./lima.yaml}'
    export SPIKE_ACCOUNT='${spike-account}/bin/spike-account'

    ${builtins.readFile ./sandbox-lib.sh}

    sandbox_main "$@"
  '';

  meta = {
    description = "Run one spike task inside a disposable NixOS worker VM";
    platforms = lib.platforms.linux;
  };
}
