inputs:
{ pkgs, lib }:

let
  lima = import ../../lib/lima.nix inputs { inherit pkgs; };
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

  text = ''
    export SANDBOX_LIMA_YAML='${./lima.yaml}'

    ${builtins.readFile ./sandbox-lib.sh}

    sandbox_main "$@"
  '';

  meta = {
    description = "Run one spike task inside a disposable NixOS worker VM";
    platforms = lib.platforms.linux;
  };
}
