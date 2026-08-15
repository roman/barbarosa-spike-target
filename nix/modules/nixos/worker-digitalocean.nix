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
