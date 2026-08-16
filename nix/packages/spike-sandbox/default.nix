inputs:
{
  pkgs,
  lib,
  # Whether this build can drive a Lima VM. It can on a laptop, which is where
  # the default comes from. It cannot on a droplet, and there the cost is not
  # merely unused bytes: nix/lib/lima.nix overrides the package, so the result
  # is not in the binary cache and a fresh machine builds Lima and qemu from
  # source before the first job can start. That was ten minutes of a one-core
  # droplet with nothing to show for it.
  withLimaProvider ? true,
}:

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
  runtimeInputs =
    (with pkgs; [
      coreutils
      findutils
      gawk
      git
      gnutar
      jq
      openssh
      util-linux
    ])
    ++ lib.optionals withLimaProvider [
      lima
      pkgs.qemu
    ];

  # Named as a store path for the same reason spike-weekly names its poller:
  # installed on its own, this script has no sibling on PATH to discover, and an
  # unresolved account writer would lose the run rather than the row.
  #
  # SANDBOX_LIMA_YAML is what tells the wrapper this build has the provider, so
  # a build without it refuses `lima` rather than booting nothing and blaming
  # the operator's arguments.
  text = ''
    ${lib.optionalString withLimaProvider "export SANDBOX_LIMA_YAML='${./lima.yaml}'"}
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
