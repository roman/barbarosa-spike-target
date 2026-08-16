inputs:
{ pkgs, ... }:

# A worker that boots as a DigitalOcean droplet. The `do` image format brings
# nixpkgs' digital-ocean-config.nix, which handles disk, boot and metadata; what
# it does not bring is an account for a session to run as.

let
  # Named once. The module creates the account and the wrapper connects to it,
  # and the two have to agree.
  user = "worker";
in
{
  imports = [ (import ./worker.nix inputs) ];

  # Claude Code refuses --dangerously-skip-permissions, which is what
  # bypassPermissions asks for, when the user is root. DigitalOcean logs you in
  # as root, so without this no session on a droplet can act on the repository
  # at all -- it exits before it starts.
  users.users.${user} = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    # Named rather than left to default: NixOS keeps bash in the store, so the
    # /bin/bash a default implies does not exist on the guest.
    shell = pkgs.bashInteractive;
  };

  # A session is unprivileged only in that it is not root. Inside the machine it
  # can do as it likes, because the containment is the worker rather than the
  # account -- a guest that survives a session wrecking it is the point of
  # running one. These two lines plus wheel above are what nixos-lima gives its
  # guest, and matching them is what keeps a task that works on one worker
  # working on the other.
  #
  # Declared here rather than in the shared module because that module cannot
  # name a user, and stating the policy beside a platform that already supplies
  # its own would concatenate the two lists.
  security.sudo.wheelNeedsPassword = false;
  nix.settings.trusted-users = [ "@wheel" ];

  # One host key, of one type. The wrapper pins the key it generated, and a
  # second key it never saw is one sshd could offer instead -- leaving the
  # connection unverified in exactly the case pinning exists to close.
  services.openssh.hostKeys = [
    {
      path = "/etc/ssh/ssh_host_ed25519_key";
      type = "ed25519";
    }
  ];

  # user-data is read for the host key below and nothing else. nixpkgs' own
  # digitalocean-init reads the same field expecting a Nix expression, and
  # rebuilds the system when it finds one; a second reader of one string is a
  # way for a host key to become a configuration change.
  virtualisation.digitalOcean.rebuildFromUserData = false;

  # A droplet generates its host key on first boot, and nothing tells the
  # machine that created it what that key is: DigitalOcean exposes no console
  # output, so there is nothing to read the fingerprint from. The creator
  # generates the key instead and passes it in here, which is what lets it
  # verify the droplet answering is the one it made -- the connection carries
  # both of the run's secrets.
  #
  # The key is readable from the metadata service by anything on the droplet,
  # without privilege. That costs nothing here, because the session already
  # holds passwordless sudo and could read /etc/ssh directly, but it is the
  # reason this is a worker's arrangement rather than a general one.
  systemd.services.digitalocean-worker-host-key = {
    description = "Install the ssh host key the droplet's creator generated";
    wantedBy = [ "multi-user.target" ];
    path = [
      pkgs.jq
      pkgs.openssh
    ];
    # Only the private key. sshd derives the public half, and writing a .pub
    # here would be a second file to get wrong on a path where getting it wrong
    # is silent.
    #
    # Written aside and installed, for the reason the keys unit below gives: a
    # redirection creates its target before jq runs, and an empty host key file
    # would satisfy the condition below for the rest of the machine's life.
    script = ''
      set -e
      jq -er '.user_data | fromjson | .ssh_host_ed25519_key' /run/do-metadata/v1.json \
        >"$RUNTIME_DIRECTORY/key"
      install -m 0600 -o root -g root "$RUNTIME_DIRECTORY/key" /etc/ssh/ssh_host_ed25519_key
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "worker-host-key";
    };
    unitConfig = {
      # Failing is the correct outcome for a droplet created without a key in
      # its user-data, by hand or by something else. sshd starts regardless and
      # generates its own, so the image stays usable; what it does not do is
      # come up claiming an identity nobody chose.
      ConditionPathExists = "!/etc/ssh/ssh_host_ed25519_key";
      # sshd-keygen as well as sshd, and this is the whole of whether any of
      # this works. That unit has no ordering of its own and writes the key
      # immediately; this one cannot start until the metadata service has
      # finished fetching over the network, so it loses by seconds every time.
      # Losing is silent rather than loud: the key it would have installed is
      # already there, so the condition above turns the lost race into a skip,
      # and sshd comes up serving a key nobody chose. Before= is ordering only,
      # so a droplet whose user-data carries no key still gets one.
      Before = [
        "sshd.service"
        "sshd-keygen.service"
      ];
      After = [ "digitalocean-metadata.service" ];
      Requires = [ "digitalocean-metadata.service" ];
    };
  };

  # DigitalOcean's own service writes the account's public keys to root and
  # stops there, so the same keys have to be given to the account the session
  # runs as. Ordered exactly as that service is: after the metadata is on disk,
  # before sshd starts, and skipped once the file exists so a reboot does not
  # overwrite a key someone added by hand.
  systemd.services.digitalocean-worker-ssh-keys = {
    description = "Give the worker account the ssh keys DigitalOcean provides";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.jq ];
    # Written aside and moved into place, because a redirection creates its
    # target before the command producing the content runs. A droplet created
    # without keys makes jq exit non-zero having written nothing, and the empty
    # file left behind would satisfy the condition below for the rest of the
    # machine's life -- leaving an account nobody can reach on a machine whose
    # only other way in is the web console.
    script = ''
      set -e
      jq -er '.public_keys[]' /run/do-metadata/v1.json >"$RUNTIME_DIRECTORY/keys"
      install -d -m 0700 -o ${user} -g users /home/${user}/.ssh
      install -m 0600 -o ${user} -g users \
        "$RUNTIME_DIRECTORY/keys" /home/${user}/.ssh/authorized_keys
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "worker-ssh-keys";
    };
    unitConfig = {
      ConditionPathExists = "!/home/${user}/.ssh/authorized_keys";
      Before = [ "sshd.service" ];
      After = [ "digitalocean-metadata.service" ];
      Requires = [ "digitalocean-metadata.service" ];
    };
  };
}
