#!/usr/bin/env bash
# shellcheck shell=bash
#
# Creating a DigitalOcean droplet, proving which machine answers for it, and
# destroying it again.
#
# Two callers need this. The wrapper brings up a worker for one job and takes
# it away afterwards. The dispatcher puts an orchestrator in front of that
# wrapper so a run does not need the laptop awake. They hold different droplets
# at the same time, so nothing here reads a caller's variables: every function
# takes the droplet it acts on.
#
# What the two callers do not share is policy. The wrapper refuses to create
# beside a droplet an earlier run left behind; the dispatcher reuses the one it
# finds. Those decisions stay with the caller, and so do the messages, because
# a message about a worker and a message about an orchestrator send an operator
# to different places.
#
# doctl is expected on PATH and expected to carry a token. Neither is checked
# here.

# The options that check a droplet against the key its creator chose, set into
# the array the caller names. A nameref rather than a printed list, because a
# caller that misread the output would fall back to ssh's defaults -- which
# accept a key nobody chose, in exactly the case this function exists to close.
#
# Written for one droplet alone rather than into the operator's known_hosts,
# which DigitalOcean's address recycling would turn into a file that refuses
# the next droplet to reuse the address. The system-wide file is emptied for
# the connection too, since a pin that also accepts anything in
# /etc/ssh/ssh_known_hosts is not a pin.
#
# One algorithm, because a worker image carries one host key of one type: an
# offer of any other is a machine that is not the one that was created.
droplet_pin_host_key() {
  local dir="$1" address="$2"
  # Named for this function rather than for its role, because bash refuses a
  # nameref that points at a variable of its own name and the caller chooses
  # that name.
  local -n _droplet_pinned_options="$3"
  local known_hosts="$dir/known_hosts" public_key

  # Read before it is written, because printf succeeds whatever the substitution
  # inside it did. A known_hosts holding an address and no key rejects every key
  # the droplet offers, and the operator is told the machine presented the wrong
  # one when the truth is that this side never had the right one.
  public_key="$(cat "$dir/host_key.pub")" || return 1
  [[ -n $public_key ]] || return 1
  printf '%s %s\n' "$address" "$public_key" >"$known_hosts" || return 1

  _droplet_pinned_options=(
    -o StrictHostKeyChecking=yes
    -o "UserKnownHostsFile=$known_hosts"
    -o GlobalKnownHostsFile=/dev/null
    -o HostKeyAlgorithms=ssh-ed25519
  )
}

# The key the droplet will present, and the user-data that delivers it.
#
# A droplet generates its host key on first boot and nothing tells the machine
# that created it what that key is: DigitalOcean exposes no console output, so
# there is nothing to read a fingerprint from, and the only channel to the
# machine is the connection the key would be verifying. The creator chooses the
# key instead. nix/modules/nixos/worker-digitalocean.nix installs it before
# sshd starts.
#
# One key per droplet. A key shared between droplets would be worse than none,
# because one compromised machine could then answer for every later one.
#
# JSON because the guest reads it with jq, and a file rather than a flag
# because a private key in argv is the exposure spike-audit exists to detect on
# the guest and is no better on this side.
droplet_write_host_key() {
  local dir="$1" name="$2" rc=0

  # The user-data carries the private half, so it is as much a secret as the key
  # file ssh-keygen writes with 0600 of its own. A redirection creates its target
  # at the ambient umask, which on most machines is world-readable; the directory
  # above is the only thing that would have stopped anyone reading it.
  local previous_umask
  previous_umask="$(umask)"
  umask 077

  ssh-keygen -q -t ed25519 -N '' -C "$name" -f "$dir/host_key" || rc=1
  [[ $rc -ne 0 ]] ||
    jq -n --rawfile key "$dir/host_key" \
      '{ ssh_host_ed25519_key: $key }' >"$dir/user-data.json" || rc=1

  umask "$previous_umask"
  return "$rc"
}

# Prints "<id> <address>" for the droplet with this name under this tag, and
# nothing when there is none. The tag narrows the search to droplets barbarosa
# created, so a machine of the operator's that happens to share the name is not
# adopted.
#
# A failed listing returns non-zero and is not the same answer as an empty one:
# a caller cannot conclude anything about a machine it could not look for.
#
# awk reads the listing to the end rather than exiting on the first match. Under
# pipefail an early exit closes the pipe, and doctl then takes SIGPIPE and
# reports 141 once the listing is long enough to outrun the pipe buffer -- which
# every caller here reads as "the listing failed", on the runs where it
# succeeded.
droplet_find() {
  local tag="$1" name="$2"

  doctl compute droplet list --tag-name "$tag" \
    --format ID,Name,PublicIPv4 --no-header |
    awk -v name="$name" '$2 == name && !found { print $1, $3; found = 1 }'
}

# Polls until the probe succeeds, and returns non-zero when the deadline
# passes. What that failure means is the caller's to say.
#
# The probe's own errors are discarded while polling, because a droplet refuses
# connections for the first half-minute of its life and sixty copies of that
# would bury whatever the run says afterwards. The last attempt is shown,
# because why a droplet never answered is in ssh's message and nowhere else.
droplet_await_answer() {
  local description="$1" timeout="$2" interval="$3"
  shift 3

  local started waited=0
  started="$(date +%s)"
  echo ">>> Waiting for $description"

  until "$@" 2>/dev/null; do
    waited=$(($(date +%s) - started))
    if [[ $waited -ge $timeout ]]; then
      "$@" || true
      return 1
    fi
    sleep "$interval"
  done

  echo ">>> Ready after $(($(date +%s) - started))s"
}

# DigitalOcean accepts a delete before it stops listing the droplet, and
# creating in that window is refused for a machine that is already going away.
#
# Anything else answering to this name is a different machine, and whether to
# create beside it is the caller's decision rather than this one's.
droplet_await_gone() {
  local tag="$1" name="$2" id="$3" timeout="$4"
  local started waited=0 remaining

  started="$(date +%s)"
  while true; do
    remaining="$(droplet_find "$tag" "$name")" || return 2
    [[ ${remaining%% *} == "$id" ]] || return 0

    waited=$(($(date +%s) - started))
    [[ $waited -lt $timeout ]] || return 1
    sleep 2
  done
}
