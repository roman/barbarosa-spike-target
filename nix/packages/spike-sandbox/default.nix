inputs:
{ pkgs, lib }:

let
  lima = import ../../lib/lima.nix inputs { inherit pkgs; };
  spike-account = import ../spike-account inputs { inherit pkgs lib; };
in
pkgs.writeShellApplication {
  name = "spike-sandbox";

  # doctl is deliberately absent. It carries the DigitalOcean token, which is
  # the operator's rather than this package's, and the one on their PATH is
  # usually a wrapper that supplies it. Putting a bare doctl here would shadow
  # that wrapper and authenticate as nobody. sandbox_check_provider refuses the
  # run when PATH has none.
  runtimeInputs = [
    lima
    pkgs.coreutils
    pkgs.findutils
    pkgs.gawk
    pkgs.git
    pkgs.gnutar
    pkgs.jq
    pkgs.openssh
    pkgs.qemu
    pkgs.util-linux
  ];

  # Named as a store path for the same reason spike-weekly names its poller:
  # installed on its own, this script has no sibling on PATH to discover, and an
  # unresolved account writer would lose the run rather than the row.
  text = ''
    export SANDBOX_LIMA_YAML='${./lima.yaml}'
    export SPIKE_ACCOUNT='${spike-account}/bin/spike-account'

    ${builtins.readFile ../../../scripts/secret-lib.sh}

    ${builtins.readFile ../../../scripts/droplet-lib.sh}

    ${builtins.readFile ./sandbox-lib.sh}

    sandbox_main "$@"
  '';

  meta = {
    description = "Run one spike task inside a disposable NixOS worker VM";
    platforms = lib.platforms.linux;
  };
}
