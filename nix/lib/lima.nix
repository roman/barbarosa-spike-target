inputs:
{ pkgs }:

# Shared by the spike-sandbox wrapper and the devenv shell so both drive the
# workers with the same limactl. Lima stores an instance config at creation and
# reads it back on every start, so a shell holding a different version than the
# one that created a VM is a schema mismatch waiting to happen.
#
# nixos-lima pins its own nixpkgs-unstable, which is where a lima new enough
# for the guest agents lives.
let
  pkgs-unstable = import inputs.nixos-lima.inputs.nixpkgs-unstable {
    inherit (pkgs.stdenv.hostPlatform) system;
  };
in
pkgs-unstable.lima.override {
  withAdditionalGuestAgents = true;
  qemu = pkgs.qemu;
}
