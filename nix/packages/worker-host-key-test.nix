inputs:
{ pkgs, lib }:

# Boots the DigitalOcean worker module and asks sshd which host key it offers.
# The answer must be the key the machine was given, not one it made for itself.
#
# worker-digitalocean.nix decides when that key is installed. Only a booted
# machine shows whether it was installed at all. A unit that starts too late is
# skipped, not failed, so systemd reports success either way.

let
  # worker.nix sets nixpkgs.config, because it installs claude-code and that
  # package is unfree. A test node is built from a nixpkgs instance made outside
  # the module system, and such a node may not set nixpkgs.config at all. So the
  # permission is given to the instance here.
  #
  # This allows every unfree package rather than claude-code alone. It applies
  # to one test VM, so the wider permission costs nothing, and the image keeps
  # the narrow rule. Removing claude-code from the node would be cheaper still,
  # but the option that holds it also gives the test driver's shell its
  # coreutils, and a node without those never answers the driver.
  testPkgs = import inputs.nixpkgs {
    inherit (pkgs.stdenv.hostPlatform) system;
    config.allowUnfree = true;
  };

  keys = import "${inputs.nixpkgs}/nixos/tests/ssh-keys.nix" testPkgs;

  # Type and key. ssh-keyscan prints no comment field, so neither does this.
  expectedPublicKey = lib.concatStringsSep " " (
    lib.take 2 (lib.splitString " " keys.snakeOilEd25519PublicKey)
  );
in
testPkgs.testers.nixosTest {
  name = "worker-host-key";

  nodes.worker =
    {
      config,
      modulesPath,
      ...
    }:
    {
      imports = [
        (import ../modules/nixos/worker-digitalocean.nix inputs)
        # Imported for one option, virtualisation.digitalOcean.rebuildFromUserData.
        # A droplet gets that option from the image format, which also sets up a
        # bootloader and a root filesystem. A test VM provides both itself.
        "${modulesPath}/virtualisation/digital-ocean-init.nix"
      ];

      # A droplet gets sshd from the image format. This node needs it turned on,
      # or there is no sshd to install a key for and nothing to ask.
      services.openssh.enable = true;

      # Emptied because the instance above already grants the permission, and
      # this node may not set nixpkgs.config.
      nixpkgs.config = lib.mkForce { };

      # Replaces the unit digital-ocean-config.nix provides, which reads the
      # droplet's metadata from http://169.254.169.254.
      #
      # The sleep is deliberate. On a droplet this unit waits for the network
      # and sshd-keygen waits for nothing, so sshd-keygen starts first unless
      # something orders it later. A stub that answered at once would hide that,
      # and the test would pass whether or not the ordering was correct.
      #
      # The stub keeps the real unit's ordering. This test is about ordering,
      # and systemd resolves a dependency cycle by dropping one edge. A stub
      # with fewer edges cannot produce a cycle, so it cannot show one either.
      systemd.services.digitalocean-metadata = {
        description = "Serve canned DigitalOcean metadata";
        path = [ testPkgs.jq ];
        script = ''
          set -eu
          sleep 3
          jq -n --rawfile key ${keys.snakeOilEd25519PrivateKey} \
                --arg pub ${lib.escapeShellArg keys.snakeOilEd25519PublicKey} \
            '{ user_data: ({ ssh_host_ed25519_key: $key } | tojson),
               public_keys: [ $pub ] }' >"$RUNTIME_DIRECTORY/v1.json"
          chmod 600 "$RUNTIME_DIRECTORY/v1.json"
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          RuntimeDirectory = "do-metadata";
          RuntimeDirectoryPreserve = "yes";
        };
        unitConfig.After = [
          "network-pre.target"
        ]
        ++ lib.optional config.networking.dhcpcd.enable "dhcpcd.service"
        ++ lib.optional config.systemd.network.enable "systemd-networkd.service";
      };
    };

  testScript = ''
    worker.wait_for_unit("sshd.service")

    # This asks sshd over a connection instead of reading the key file. A client
    # sees what sshd offers, and that is what has to be correct. It asks for no
    # particular key type, so a second key of another type arrives as a second
    # line and the next assertion catches it.
    offered = worker.succeed(
        "ssh-keyscan localhost 2>/dev/null | grep -v '^#'"
    ).strip().splitlines()

    assert len(offered) == 1, f"sshd offers more than one host key: {offered}"

    presented = " ".join(offered[0].split()[1:3])
    expected = "${expectedPublicKey}"
    assert presented == expected, (
        f"sshd offers a host key nobody chose\n  offered:  {presented}\n  expected: {expected}"
    )

    # The assertion above works only while the stub is slow enough. That is a
    # property of this test, not of the code it checks. This one reads the
    # ordering systemd resolved, so load cannot affect it, and it fails as soon
    # as the ordering changes.
    worker.succeed(
        "systemctl show -p After --value sshd-keygen.service"
        " | grep -qw digitalocean-worker-host-key.service"
    )

    # The unit skips when a key already exists, which is what happens when it
    # starts too late. A skipped unit is inactive, so this catches that.
    worker.succeed("systemctl is-active digitalocean-worker-host-key.service")

    # The session's account reads its keys from the same metadata. A droplet
    # needs both that and the host key to be reachable.
    worker.succeed("test -s /home/worker/.ssh/authorized_keys")
  '';
}
