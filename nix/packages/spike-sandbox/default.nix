inputs:
{ pkgs, lib }:

let
  # Lima's guest agents are needed for the SSH forward the git seed rides on,
  # and the host qemu is reused rather than pulling a second one.
  pkgs-unstable = import inputs.nixos-lima.inputs.nixpkgs-unstable {
    inherit (pkgs.stdenv.hostPlatform) system;
  };
  lima = pkgs-unstable.lima.override {
    withAdditionalGuestAgents = true;
    qemu = pkgs.qemu;
  };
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
