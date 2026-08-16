_inputs:
{ pkgs, lib }:

pkgs.writeShellApplication {
  name = "spike-dispatch";

  # doctl is deliberately absent, for the reason spike-sandbox gives: it carries
  # the DigitalOcean token, and the one on the operator's PATH is usually a
  # wrapper that supplies it. A bare doctl here would shadow that wrapper and
  # authenticate as nobody.
  runtimeInputs = with pkgs; [
    coreutils
    findutils
    gawk
    git
    gnused
    jq
    openssh
    util-linux
  ];

  text = ''
    ${builtins.readFile ../../../scripts/secret-lib.sh}

    ${builtins.readFile ../../../scripts/droplet-lib.sh}

    ${builtins.readFile ../../../scripts/dispatch-lib.sh}

    dispatch_main "$@"
  '';

  meta = {
    description = "Hand a job to an orchestrator droplet, so the run does not need this laptop";
    platforms = lib.platforms.linux;
  };
}
