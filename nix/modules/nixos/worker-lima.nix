inputs:

# A worker that boots as a Lima guest. The guest module cannot travel to a
# platform Lima does not manage: beyond the agents limactl talks to, it pins the
# disk layout, the bootloader and the state version.

{
  imports = [
    (import ./worker.nix inputs)
    "${inputs.nixos-lima}/lima.nix"
  ];
}
