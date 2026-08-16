inputs:
{ pkgs, lib }:

let
  spike-sandbox = import ../spike-sandbox inputs { inherit pkgs lib; };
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
