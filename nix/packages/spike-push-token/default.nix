_inputs:
{ pkgs, lib }:

pkgs.writeShellApplication {
  name = "spike-push-token";

  runtimeInputs = with pkgs; [
    coreutils
    curl
    jq
    openssl
  ];

  text = builtins.readFile ../../../scripts/spike-push-token.sh;

  meta = {
    description = "Mint a short-lived, repository-scoped GitHub push token for one run";
    platforms = lib.platforms.linux;
  };
}
