inputs:
{ pkgs, lib }:

let
  # Without the Lima provider. This runs on a droplet, which has no VM to boot
  # and no laptop to protect, and nix/lib/lima.nix overrides the package so it
  # is not in the binary cache -- a droplet carrying it builds Lima and qemu
  # from source on one core before the first job can start.
  spike-sandbox = import ../spike-sandbox inputs {
    inherit pkgs lib;
    withLimaProvider = false;
  };
in
pkgs.writeShellApplication {
  name = "spike-orchestrate";

  # doctl is present here, unlike in spike-sandbox and spike-dispatch. Those two
  # run on the operator's laptop, where a doctl wrapper already holds the token
  # and bundling a bare one shadows it. This runs on a droplet, where there is
  # no wrapper to shadow and the token arrives in DIGITALOCEAN_ACCESS_TOKEN.
  # spike-sandbox is run as a child and finds it on the PATH inherited here.
  runtimeInputs = with pkgs; [
    coreutils
    curl
    doctl
    findutils
    git
    jq
    openssh
    spike-sandbox
    util-linux
  ];

  text = ''
    ${builtins.readFile ../../../scripts/orchestrate-lib.sh}

    orchestrate_main "$@"
  '';

  meta = {
    description = "Run queued jobs on workers from a droplet, and delete that droplet once the queue stays empty";
    platforms = lib.platforms.linux;
  };
}
