#!/usr/bin/env bash
# shellcheck shell=bash
#
# Runs one spike task on a worker instead of on the laptop. The session gets
# bypassPermissions either way; the worker bounds where that grant reaches.
#
# A worker is a Lima VM on the laptop or a DigitalOcean droplet, chosen by
# SANDBOX_PROVIDER. Which one it is reaches only the provider sections below;
# the rest of this file drives a worker it cannot identify.
#
# Nothing is mounted from the host either way, so the project travels as a git
# push over SSH into a bare repo on the worker, and the work travels back as a
# branch fetched from the worker's working clone. Git never touches GitHub, so
# no ssh-agent, deploy key, or PAT is involved.
#
# Expected env (set by the Nix wrapper):
#   SANDBOX_LIMA_YAML        path to lima.yaml in /nix/store
#
# Expected env (set by the user):
#   CLAUDE_CODE_OAUTH_TOKEN   from `claude setup-token` on the host
#   SANDBOX_PROVIDER          lima (the default) or digitalocean
#   SANDBOX_DROPLET_IP        the address of a droplet the operator created and
#                             owns. Unset, the wrapper creates one for the run
#                             and destroys it afterwards.
#   SANDBOX_DROPLET_IMAGE     image id to create from (`doctl compute image
#                             list-user`)
#   SANDBOX_DROPLET_SSH_KEYS  key ids or fingerprints to embed (`doctl compute
#                             ssh-key list`)
#   SANDBOX_DROPLET_REGION    region slug, defaulting to sfo3
#   SANDBOX_DROPLET_SIZE      size slug, defaulting to s-1vcpu-2gb

# One Lima VM per label, so runs with different labels are independent and can
# be launched together. That is the only way to ask whether the shared rate
# window caps parallelism ahead of the worker count, which is A1.
INSTANCE_PREFIX="${SANDBOX_INSTANCE_PREFIX:-barbarosa-worker}"
# Every guest path carries the label, because a worker is not necessarily one
# run's own. Under Lima each label gets its own VM and these could be constants;
# a droplet is shared between labels, and spike-batch launches concurrent runs.
# Sharing them would let a second run clear the first's output directory,
# overwrite the runner script a detached job is still reading, and hand each
# wrapper the other's exit code and ledger row -- two runs reported as two
# successes from one result. Keeping the label in the path puts that isolation
# where every provider gets it, rather than in a per-label VM that only one
# provider has.
GUEST_OUT_ROOT="/tmp/spike-out"
# Outside GUEST_OUT_DIR, which the launcher clears before every run.
GUEST_RUNNER_ROOT="/tmp/spike-runner"
# A ceiling on waiting, not on the job: the job is detached and keeps running.
# The longest run recorded so far is 668 seconds, so this is an order of
# magnitude of headroom before the wrapper stops watching and says where to
# look.
SANDBOX_RUN_TIMEOUT="${SANDBOX_RUN_TIMEOUT:-7200}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/barbarosa"

sandbox_usage() {
  cat <<'EOF'
Usage: spike-sandbox --label L --task-file F --model M --permission-mode P
                     [--out-dir DIR] [--reset]

Runs one spike task on a barbarosa worker and brings back both the ledger row
and the branch the session committed.

Required:
  --label            Ledger label for this run (e.g. s1-01). Also names the
                     branch the work comes back on.
  --task-file        Prompt file, given as a path inside this repository. It
                     must be committed: the guest sees the pushed tree, not the
                     working tree.
  --model            Model to run (e.g. sonnet, opus).
  --permission-mode  Passed through to claude in the guest. bypassPermissions
                     is the point of running on a worker.
  --max-budget-usd   Ceiling on what the run may spend, passed through. Bounds
                     what one runaway session takes from an allowance every
                     other worker shares.

Optional:
  --out-dir          Host spike directory (default: $PWD/spikes/s1).
  --reset            Delete the worker first, so the run starts on one no
                     earlier session has touched. A droplet named by
                     SANDBOX_DROPLET_IP is the operator's and the flag is
                     refused for it; otherwise this removes a droplet a killed
                     wrapper left behind under this label.
  --warm             Build the image, boot the worker and seed the repository,
                     then stop without running the task. Used to take worker
                     setup out of the way before timing concurrent runs.
  --attach           Rejoin a run already in flight on the worker instead of
                     starting one: wait for it to finish, then collect the
                     capture and the branch. The job is detached from the
                     connection that started it, so losing that connection
                     costs the wrapper rather than the run.

Both --warm and --attach need a worker that outlives one run, so both are
refused for a droplet this wrapper would create. Name one with
SANDBOX_DROPLET_IP to use them.

Requires CLAUDE_CODE_OAUTH_TOKEN in the environment. It is piped to the guest
over stdin per run, so it stays out of argv and off the worker's disk.

BARBAROSA_PUSH_TOKEN is optional and travels the same way. Mint one with
spike-push-token; it expires in an hour, so mint it per run rather than keeping
one. Without it the guest can still commit, and any push to a remote that wants
authentication fails.

SANDBOX_PROVIDER picks the worker: lima (the default) boots a VM on this
laptop, digitalocean creates a droplet from SANDBOX_DROPLET_IMAGE and destroys
it when the run ends. Set SANDBOX_DROPLET_IP to drive a droplet you created
instead; the wrapper never destroys one it did not create.

A droplet outliving its wrapper bills by the hour. Every one created here is
tagged, so the ones a crash left behind are:

  doctl compute droplet list --tag-name barbarosa-worker
  doctl compute droplet delete --tag-name barbarosa-worker --force
EOF
}

# Every failure that reaches here is part of the run's account, so the reason
# is kept for the exit handler to write down. The ending is not set here: by the
# time the capture is being collected the run has already ended for a reason of
# its own, and overwriting it with "the wrapper died" would lose the answer.
sandbox_die() {
  echo "spike-sandbox: $1" >&2
  ACCOUNT_DETAIL="$1"
  exit 2
}

# The account is armed before anything can fail and written from a trap, because
# the case it exists to catch is the wrapper that launched no run at all. A row
# written only on the paths that reached a guest would be missing from exactly
# the runs that need it.
sandbox_arm_account() {
  ACCOUNT_OUT="$1/account.jsonl"
  ACCOUNT_LABEL="$2"
  ACCOUNT_ENDING="RunNeverStarted"
  ACCOUNT_STARTED_AT=""
  ACCOUNT_EXIT_CODE=""
  ACCOUNT_COMMITS=""
  ACCOUNT_DETAIL=""
  ACCOUNT_WORKER=""
  mkdir -p "$1"
  trap sandbox_on_exit EXIT
}

sandbox_on_exit() {
  rm -f "${RUNTIME_LIMA_YAML:-}"
  # errexit is live inside a trap, and a non-zero return from any step here
  # abandons the rest of it. The row must not be able to cost the teardown, nor
  # the teardown the row.
  sandbox_write_account_row || true
  # Guarded rather than dispatched unconditionally: a wrapper that died because
  # the provider name was wrong would otherwise call into a function name that
  # does not exist, and the run's exit status would become the shell's
  # complaint about it rather than the refusal the caller is owed.
  [[ -z ${OWNED_WORKER:-} ]] || sandbox_destroy_worker
  # A host key is a secret with nothing left to protect once the machine it
  # identified is gone.
  [[ -z ${RUNTIME_HOST_KEY_DIR:-} ]] || rm -rf "$RUNTIME_HOST_KEY_DIR"
}

sandbox_write_account_row() {
  [[ -n ${ACCOUNT_ENDING:-} ]] || return 0

  # The worker this wrapper created takes precedence, because a provider that
  # creates one learns its identity partway through preparation -- and a run
  # that died bringing a droplet up has a droplet to name.
  local worker="${OWNED_WORKER:-${ACCOUNT_WORKER:-}}"

  local args=(--out "$ACCOUNT_OUT" --label "$ACCOUNT_LABEL" --ending "$ACCOUNT_ENDING")
  [[ -n $ACCOUNT_STARTED_AT ]] && args+=(--started-at "$ACCOUNT_STARTED_AT")
  [[ -n $ACCOUNT_EXIT_CODE ]] && args+=(--exit-code "$ACCOUNT_EXIT_CODE")
  [[ -n $ACCOUNT_COMMITS ]] && args+=(--commits "$ACCOUNT_COMMITS")
  [[ -n $ACCOUNT_DETAIL ]] && args+=(--detail "$ACCOUNT_DETAIL")
  [[ -n ${WORK_BRANCH:-} ]] && args+=(--branch "$WORK_BRANCH")
  [[ -n $worker ]] && args+=(--worker "$worker")

  # A failure to record the run must not also decide its exit status: the
  # run's own outcome is the one the caller is owed.
  "$SPIKE_ACCOUNT" "${args[@]}" ||
    echo "spike-sandbox: could not write the account row to $ACCOUNT_OUT" >&2
}

# --- The worker, and how the wrapper reaches it ------------------------------
#
# The wrapper asks a worker only for what the operations below name: a shell,
# the environment git needs to reach it, a URL for a repository path on it, how
# it is identified in the account, what to tell a human who has to take over,
# and the means to bring one up and tear one down. Everything outside the two
# provider sections is written against these and never learns which kind of
# worker answered.
#
# lima is the default because every spike run recorded so far was launched
# without this set, and a default that moved would point those invocations at a
# machine in a data centre.
SANDBOX_PROVIDER="${SANDBOX_PROVIDER:-lima}"

# The worker id, when this wrapper is the one that brought the worker up. Only
# then is it torn down again: a machine the operator created is theirs, and a
# wrapper that removed it would take away something they may still be using.
OWNED_WORKER=""

sandbox_ssh() { "${SANDBOX_PROVIDER}_ssh" "$@"; }
sandbox_git_ssh_command() { "${SANDBOX_PROVIDER}_git_ssh_command"; }
sandbox_guest_url() { "${SANDBOX_PROVIDER}_guest_url" "$1"; }
sandbox_shell_hint() { "${SANDBOX_PROVIDER}_shell_hint"; }
sandbox_worker_id() { "${SANDBOX_PROVIDER}_worker_id"; }
sandbox_prepare_worker() { "${SANDBOX_PROVIDER}_prepare_worker"; }
sandbox_reset_worker() { "${SANDBOX_PROVIDER}_reset_worker"; }
sandbox_destroy_worker() { "${SANDBOX_PROVIDER}_destroy_worker"; }

# Checked before anything is built or booted, because choosing the worker is the
# first thing that can be wrong and the last to announce itself. Every way it
# fails ends with the wrapper talking to the wrong machine or to none, and from
# downstream that is indistinguishable from a run that did nothing.
#
# The flag argument is empty, or names whichever of --warm and --attach was
# asked for. Both need a worker that outlives one run, which is a thing only
# some providers have.
sandbox_check_provider() {
  local persistent_worker_flag="$1"

  case "$SANDBOX_PROVIDER" in
    lima)
      [[ -n ${SANDBOX_LIMA_YAML:-} ]] ||
        sandbox_die "SANDBOX_LIMA_YAML is unset; the Nix wrapper sets it, so this is a broken install rather than a missing argument"
      ;;
    digitalocean)
      command -v doctl >/dev/null ||
        sandbox_die "SANDBOX_PROVIDER=digitalocean needs doctl on PATH; it is how a droplet is created, found and destroyed"
      # An address names a droplet that already exists, which needs nothing
      # else asked of it.
      [[ -z ${SANDBOX_DROPLET_IP:-} ]] || return 0
      # A droplet this wrapper creates is brought up for one run and destroyed
      # with it. There is no run on it to rejoin and no later run for it to be
      # ready for, and creating one to answer either would bill for a machine
      # that could not do what was asked.
      [[ -z $persistent_worker_flag ]] ||
        sandbox_die "$persistent_worker_flag needs a droplet that outlives one run; name one with SANDBOX_DROPLET_IP"
      # Neither of these has a default worth guessing at: the wrong image runs
      # a session on something that is not a worker, and a droplet created
      # without a key can only be destroyed.
      [[ -n ${SANDBOX_DROPLET_IMAGE:-} ]] ||
        sandbox_die "creating a droplet needs SANDBOX_DROPLET_IMAGE, the id of the worker image (\`doctl compute image list-user\`). Set SANDBOX_DROPLET_IP instead to drive a droplet you created yourself"
      [[ -n ${SANDBOX_DROPLET_SSH_KEYS:-} ]] ||
        sandbox_die "creating a droplet needs SANDBOX_DROPLET_SSH_KEYS, the ids or fingerprints to embed in it (\`doctl compute ssh-key list\`). A droplet created without one answers nobody"
      ;;
    *)
      sandbox_die "unknown SANDBOX_PROVIDER '$SANDBOX_PROVIDER' (expected lima or digitalocean)"
      ;;
  esac
}

# --- Provider: a Lima VM on the laptop ---------------------------------------

# Every guest command goes through ssh with an explicit -T. limactl shell
# allocates a pty when its stdout is a terminal, and a pty echoes stdin back to
# the host terminal -- which would print the token into scrollback, tmux logs,
# and anything recording the session. A pty would also translate LF in the tar
# stream the capture travels in. -T removes the guesswork from both.
lima_ssh() {
  ssh -T -F "$HOME/.lima/$INSTANCE/ssh.config" "lima-$INSTANCE" "$@"
}

lima_git_ssh_command() {
  printf 'ssh -F "%s"' "$HOME/.lima/$INSTANCE/ssh.config"
}

lima_guest_url() {
  printf 'lima-%s:%s' "$INSTANCE" "$1"
}

lima_shell_hint() {
  printf 'limactl shell %s' "$INSTANCE"
}

lima_worker_id() {
  printf 'lima:%s' "$INSTANCE"
}

lima_prepare_worker() {
  lima_build_image
  lima_start_vm
}

# A Lima VM costs nothing to leave running and is reused by the next run under
# the same label, so this provider never owns the worker it prepares and this is
# never reached. It exists because the wrapper asks every provider for it.
lima_destroy_worker() { :; }

# --- Provider: a DigitalOcean droplet ----------------------------------------
#
# A droplet is created for the run and destroyed when it ends. Set
# SANDBOX_DROPLET_IP to drive one that already exists instead; the wrapper then
# neither creates nor destroys anything, because that droplet is the operator's.

# The timeouts are not tuning. Without them a droplet that stops answering
# blocks the poll loop inside ssh, so SANDBOX_RUN_TIMEOUT is never reached, no
# account row is written, and a batch waits on it forever. Lima over loopback
# cannot fail that way, which is why the Lima side never needed them.
DIGITALOCEAN_SSH_COMMON="-o LogLevel=ERROR -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=3"

# How the machine answering is established, which depends on whether this
# wrapper is the one that made it. A droplet the operator created has a host key
# nobody here has seen: DigitalOcean exposes no console output, so there is
# nothing to read the fingerprint from, and refusing to connect on that basis
# would refuse a machine doing nothing wrong. That connection carries both of
# the run's secrets and nothing proves who is on the other end of it.
#
# digitalocean_pin_host_key replaces this for a droplet the wrapper created,
# which it can check because it chose the key.
#
# An array rather than a string, because its two consumers need opposite
# things: ssh takes the options as arguments, and git takes them as a line for
# `sh -c`. A pinned known_hosts lives under TMPDIR, so one of the values is a
# path this wrapper does not choose.
DIGITALOCEAN_SSH_VERIFY=(
  -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null
  -o GlobalKnownHostsFile=/dev/null
)

# Not root, which is who DigitalOcean installs the account's SSH keys for.
# Claude Code refuses --dangerously-skip-permissions from root, and that flag is
# what bypassPermissions asks for, so a session connected as root exits before
# it can touch the repository. nix/modules/nixos/worker-digitalocean.nix creates
# this account and gives it the same keys; the two names have to agree.
DIGITALOCEAN_USER="worker"

# Carried by every droplet this wrapper creates, so the ones it failed to
# destroy can be found without knowing what they were called. A wrapper killed
# outright runs no exit handler, and the machine it started keeps billing.
DIGITALOCEAN_TAG="barbarosa-worker"

# Where the boot proof ran, and the size the cost estimate in SPK13 is written
# against. Both are defaults rather than constants because neither is load
# bearing: a run in another region measures the same thing.
DIGITALOCEAN_REGION="${SANDBOX_DROPLET_REGION:-sfo3}"
DIGITALOCEAN_SIZE="${SANDBOX_DROPLET_SIZE:-s-1vcpu-2gb}"

# A droplet reports active before it answers SSH; the boot proof measured 44
# seconds between the two. This bounds waiting for that, and expiring destroys
# the droplet rather than leaving it up.
DIGITALOCEAN_BOOT_TIMEOUT="${SANDBOX_DROPLET_BOOT_TIMEOUT:-300}"

# The same lag on the way out: DigitalOcean accepts a delete before it stops
# listing the droplet.
DIGITALOCEAN_DELETE_TIMEOUT="${SANDBOX_DROPLET_DELETE_TIMEOUT:-60}"

# The droplet this wrapper created, empty when it is driving the operator's.
DIGITALOCEAN_DROPLET_ID=""

# -T for the reasons lima_ssh gives: no pty, so the token cannot be echoed into
# the host's scrollback and the capture's tar stream is not translated.
digitalocean_ssh() {
  # shellcheck disable=SC2086  # a fixed option list, deliberately word-split
  ssh -T $DIGITALOCEAN_SSH_COMMON "${DIGITALOCEAN_SSH_VERIFY[@]}" \
    "$DIGITALOCEAN_USER@$SANDBOX_DROPLET_IP" "$@"
}

# git reaches the droplet the same way the shell does, pinned key included:
# seeding and the branch fetch travel this one, and they are the two largest
# transfers of the run. %q because git hands the result to `sh -c`, which would
# otherwise split a known_hosts path on a space in TMPDIR.
digitalocean_git_ssh_command() {
  printf 'ssh %s' "$DIGITALOCEAN_SSH_COMMON"
  printf ' %q' "${DIGITALOCEAN_SSH_VERIFY[@]}"
}

# The unprivileged account, which is also what git has to reach: the bare repo
# and the working clone live in its home, not root's.
digitalocean_guest_url() {
  printf '%s@%s:%s' "$DIGITALOCEAN_USER" "$SANDBOX_DROPLET_IP" "$1"
}

digitalocean_shell_hint() {
  printf 'ssh %s@%s' "$DIGITALOCEAN_USER" "$SANDBOX_DROPLET_IP"
}

# The droplet id when this wrapper created the droplet, because DigitalOcean
# recycles addresses: two machines weeks apart would otherwise record as one
# worker. An operator's droplet is known by the address they gave and nothing
# else, and a per-label name would be a fiction there -- several labels can
# share one droplet, and naming each differently would tell a reader of the
# account that runs were isolated when they were not.
#
# Nothing at all before either is known, so the account says no worker rather
# than naming an empty one.
digitalocean_worker_id() {
  local id="${DIGITALOCEAN_DROPLET_ID:-${SANDBOX_DROPLET_IP:-}}"
  [[ -n $id ]] || return 0
  printf 'digitalocean:%s' "$id"
}

digitalocean_prepare_worker() {
  # An operator's droplet is expected to be answering already, so a probe that
  # fails says so at once rather than waiting out a boot that is not happening.
  if [[ -n ${SANDBOX_DROPLET_IP:-} ]]; then
    # Said out loud, because every other hazard in this wrapper is. The run's
    # two secrets cross a connection to a machine nothing here can identify.
    echo ">>> Host key unverified: this droplet's key was not chosen here"
    digitalocean_probe_worker ||
      sandbox_die "$DIGITALOCEAN_USER@$SANDBOX_DROPLET_IP did not answer as an unprivileged barbarosa worker; check the droplet is running, booted the worker image, and holds your key for that account rather than only for root"
    return 0
  fi

  digitalocean_create_worker
  digitalocean_await_worker
}

# Checked rather than assumed. Under Lima a worker that will not start fails
# loudly at limactl; a droplet is an address that may answer nothing, or may
# answer as a machine that is not a worker at all. Either way the first thing to
# notice would otherwise be a failed run minutes later.
#
# The uid is part of the probe because connecting as root is the failure that
# hides best: root's keys are the ones DigitalOcean installs, so the connection
# succeeds and everything works until Claude Code refuses bypassPermissions and
# the run dies with nothing to point at.
digitalocean_probe_worker() {
  # Single quotes are intentional: the uid wanted is the guest's, so the
  # substitution has to survive to the other end rather than run here.
  # shellcheck disable=SC2016
  digitalocean_ssh '[ "$(id -u)" -ne 0 ] && command -v nix git claude >/dev/null'
}

digitalocean_create_worker() {
  # DigitalOcean lets two droplets share a name, so one left by an earlier run
  # under this label cannot be told from the one about to be created. Creating
  # beside it would leave the wrapper driving and then destroying whichever the
  # listing returned first, and the other billing unnoticed.
  local leftover
  leftover="$(digitalocean_find_worker)" ||
    sandbox_die "could not list droplets tagged $DIGITALOCEAN_TAG, so whether one is already running under '$INSTANCE' is unknown; creating one now could leave a second beside it"
  [[ -z $leftover ]] ||
    sandbox_die "a droplet named '$INSTANCE' is already running (id ${leftover%% *}), left by an earlier run. Remove it with --reset, destroy it with \`doctl compute droplet delete ${leftover%% *} --force\`, or point SANDBOX_DROPLET_IP at it to use it"

  digitalocean_make_host_key

  echo ">>> Creating droplet '$INSTANCE' ($DIGITALOCEAN_SIZE in $DIGITALOCEAN_REGION)"
  local create_rc=0
  doctl compute droplet create "$INSTANCE" \
    --image "$SANDBOX_DROPLET_IMAGE" \
    --size "$DIGITALOCEAN_SIZE" \
    --region "$DIGITALOCEAN_REGION" \
    --ssh-keys "$SANDBOX_DROPLET_SSH_KEYS" \
    --tag-name "$DIGITALOCEAN_TAG" \
    --user-data-file "$RUNTIME_HOST_KEY_DIR/user-data.json" \
    --wait >/dev/null || create_rc=$?

  # Read back from a listing rather than taken from the create's own output, and
  # read back whether or not the create reported success. Losing the wait does
  # not undo the machine, and a droplet that exists without being recorded here
  # is one nothing will ever destroy.
  local found="" id="" address=""
  found="$(digitalocean_find_worker)" ||
    sandbox_die "created a droplet named '$INSTANCE' but could not list droplets tagged $DIGITALOCEAN_TAG to find it, so it is running and nothing here will destroy it. Find it with \`doctl compute droplet list --tag-name $DIGITALOCEAN_TAG\`"
  # Split with read rather than by trimming the string: command substitution
  # eats the trailing space of a droplet that has no address yet, which would
  # otherwise leave the id standing in for one.
  read -r id address <<<"$found" || true

  if [[ -n $id ]]; then
    DIGITALOCEAN_DROPLET_ID="$id"
    OWNED_WORKER="$(digitalocean_worker_id)"
  fi

  [[ $create_rc -eq 0 ]] ||
    sandbox_die "could not create a droplet from image $SANDBOX_DROPLET_IMAGE (doctl exited $create_rc)"
  [[ -n $id ]] ||
    sandbox_die "doctl reported creating a droplet named '$INSTANCE' but no droplet by that name is tagged $DIGITALOCEAN_TAG"
  [[ -n $address ]] ||
    sandbox_die "droplet $id has no public address"

  SANDBOX_DROPLET_IP="$address"
  digitalocean_pin_host_key
  echo ">>> Droplet $id is up at $address"
}

# The creator chooses the droplet's host key, because nothing else can tell it
# what the droplet would have chosen: DigitalOcean publishes no console output,
# and the only channel to the machine is the connection the key exists to
# verify. worker-digitalocean.nix installs this before sshd starts.
#
# One key per run, thrown away with the droplet. A key shared between droplets
# would be worse than none, because one compromised worker could then answer for
# every later one.
digitalocean_make_host_key() {
  # 0700 by mktemp, and removed by the exit handler. The private key is on this
  # disk for the length of one run, which is the same bargain the temporary Lima
  # config makes and for the same reason: doctl reads a file.
  RUNTIME_HOST_KEY_DIR="$(mktemp -d)"
  ssh-keygen -q -t ed25519 -N '' -C "$INSTANCE" -f "$RUNTIME_HOST_KEY_DIR/host_key" ||
    sandbox_die "could not generate a host key for the droplet"

  # JSON because the guest reads it with jq, and a file rather than a flag
  # because a private key in argv is the exposure spike-audit exists to detect
  # on the guest and is no better on this side.
  jq -n --rawfile key "$RUNTIME_HOST_KEY_DIR/host_key" \
    '{ ssh_host_ed25519_key: $key }' >"$RUNTIME_HOST_KEY_DIR/user-data.json" ||
    sandbox_die "could not write the droplet's user-data"
}

digitalocean_pin_host_key() {
  local known_hosts="$RUNTIME_HOST_KEY_DIR/known_hosts"
  printf '%s %s\n' "$SANDBOX_DROPLET_IP" \
    "$(cat "$RUNTIME_HOST_KEY_DIR/host_key.pub")" >"$known_hosts"

  # Written for this run alone rather than into the operator's known_hosts,
  # which DigitalOcean's address recycling would turn into a file that refuses
  # the next droplet to reuse the address. The system-wide file is emptied for
  # the connection too, since a pin that also accepts anything in
  # /etc/ssh/ssh_known_hosts is not a pin.
  #
  # One algorithm, because the image carries one host key of one type: an offer
  # of any other is a machine that is not the one that was created.
  DIGITALOCEAN_SSH_VERIFY=(
    -o StrictHostKeyChecking=yes
    -o "UserKnownHostsFile=$known_hosts"
    -o GlobalKnownHostsFile=/dev/null
    -o HostKeyAlgorithms=ssh-ed25519
  )
}

# Prints "<id> <address>" for the droplet this run would use, and nothing when
# there is none. The tag narrows the search to droplets this wrapper created, so
# a machine of the operator's that happens to share the name is not adopted.
digitalocean_find_worker() {
  doctl compute droplet list --tag-name "$DIGITALOCEAN_TAG" \
    --format ID,Name,PublicIPv4 --no-header |
    awk -v name="$INSTANCE" '$2 == name { print $1, $3; exit }'
}

digitalocean_await_worker() {
  local started waited=0
  started="$(date +%s)"
  echo ">>> Waiting for $DIGITALOCEAN_USER@$SANDBOX_DROPLET_IP to answer as a worker"

  # The probe's own errors are discarded while polling. A droplet refuses
  # connections for the first half-minute of its life, and sixty copies of that
  # would bury whatever the run says afterwards.
  until digitalocean_probe_worker 2>/dev/null; do
    waited=$(($(date +%s) - started))
    if [[ $waited -ge $DIGITALOCEAN_BOOT_TIMEOUT ]]; then
      # Shown this once, because why a droplet never answered is in ssh's
      # message and nowhere else.
      digitalocean_probe_worker || true
      sandbox_die "droplet $DIGITALOCEAN_DROPLET_ID did not answer as a worker within ${DIGITALOCEAN_BOOT_TIMEOUT}s; it presented a host key other than the one it was given, or booted something other than the worker image, or never gave the $DIGITALOCEAN_USER account the keys"
    fi
    sleep 5
  done

  echo ">>> Worker ready after $(($(date +%s) - started))s"
}

# --reset promises a worker no earlier session has touched. The one thing that
# can break that promise here is a droplet an earlier run left running under
# this label, which a wrapper killed outright does: its exit handler never ran.
# Removing that is what the flag is for.
#
# The operator's droplet cannot be promised and is not this wrapper's to delete,
# so the flag is refused for it rather than quietly returning a reused machine
# while they believed it was fresh.
digitalocean_reset_worker() {
  [[ -z ${SANDBOX_DROPLET_IP:-} ]] ||
    sandbox_die "--reset will not destroy the droplet SANDBOX_DROPLET_IP names, because this wrapper did not create it. Unset SANDBOX_DROPLET_IP to have a fresh droplet created for each run, or destroy this one yourself with \`doctl compute droplet delete\`"

  local leftover id
  leftover="$(digitalocean_find_worker)" ||
    sandbox_die "could not list droplets tagged $DIGITALOCEAN_TAG, so --reset cannot promise there is no droplet left running under '$INSTANCE'"
  [[ -n $leftover ]] || return 0

  id="${leftover%% *}"
  echo ">>> Destroying droplet $id, left running under '$INSTANCE'"
  doctl compute droplet delete "$id" --force ||
    sandbox_die "could not destroy droplet $id, which is still running under '$INSTANCE'"
  digitalocean_await_gone "$id"
}

# DigitalOcean accepts the delete before it stops listing the droplet, and
# creating in that window would be refused for a machine that is already going
# away.
digitalocean_await_gone() {
  local id="$1" started waited=0 remaining
  started="$(date +%s)"

  while true; do
    remaining="$(digitalocean_find_worker)" ||
      sandbox_die "could not list droplets tagged $DIGITALOCEAN_TAG while waiting for droplet $id to stop being one"
    # Anything else under this name is a different machine, and refusing to
    # create beside it is the leftover check's job rather than this one's.
    [[ ${remaining%% *} == "$id" ]] || return 0

    waited=$(($(date +%s) - started))
    [[ $waited -lt $DIGITALOCEAN_DELETE_TIMEOUT ]] ||
      sandbox_die "droplet $id was destroyed but is still listed after ${waited}s, so --reset cannot promise a worker no earlier session has touched"
    sleep 2
  done
}

# Loud but never fatal. This runs from the exit handler, after the account row,
# and a run whose answer is already recorded must not lose it to a failure to
# tidy up. What the operator needs on that path is the id and the command.
digitalocean_destroy_worker() {
  echo ">>> Destroying droplet $DIGITALOCEAN_DROPLET_ID"
  doctl compute droplet delete "$DIGITALOCEAN_DROPLET_ID" --force ||
    echo "spike-sandbox: droplet $DIGITALOCEAN_DROPLET_ID is still running and still billing; destroy it with: doctl compute droplet delete $DIGITALOCEAN_DROPLET_ID --force" >&2
}

sandbox_main() {
  local label="" task_file="" model="" permission_mode="" reset="" warm="" attach=""
  local max_budget_usd=""
  local out_dir="$PWD/spikes/s1"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --label) label="${2:-}"; shift 2 ;;
      --task-file) task_file="${2:-}"; shift 2 ;;
      --model) model="${2:-}"; shift 2 ;;
      --permission-mode) permission_mode="${2:-}"; shift 2 ;;
      --max-budget-usd) max_budget_usd="${2:-}"; shift 2 ;;
      --out-dir) out_dir="${2:-}"; shift 2 ;;
      --reset) reset="yes"; shift ;;
      --warm) warm="yes"; shift ;;
      --attach) attach="yes"; shift ;;
      -h | --help) sandbox_usage; exit 0 ;;
      *) sandbox_usage >&2; sandbox_die "unknown argument: $1" ;;
    esac
  done

  [[ -n $label ]] || { sandbox_usage >&2; sandbox_die "--label is required"; }
  [[ -n $task_file ]] || { sandbox_usage >&2; sandbox_die "--task-file is required"; }
  [[ -n $model ]] || { sandbox_usage >&2; sandbox_die "--model is required"; }
  [[ -n $permission_mode ]] || { sandbox_usage >&2; sandbox_die "--permission-mode is required"; }
  [[ -n $max_budget_usd ]] || { sandbox_usage >&2; sandbox_die "--max-budget-usd is required"; }

  # Armed here, before the token and the repository are checked, because an
  # expired token is the likeliest way for an unattended wrapper to produce no
  # run at all — and a check that refuses before the account exists leaves that
  # run indistinguishable from one nobody scheduled.
  out_dir="$(realpath -m "$out_dir")"
  sandbox_arm_account "$out_dir" "$label"

  # Warming builds an image and boots a worker without running anything, so
  # there is no run to account for. It is cleared here rather than at the end
  # of the warm path, so a warm that fails partway does not invent a run
  # nobody intended. Arming still happened, because the exit handler also
  # owns the temporary Lima config.
  if [[ -n $warm ]]; then
    ACCOUNT_ENDING=""
  fi

  # Named rather than passed as two flags, so the refusal can quote whichever
  # one the operator typed instead of the other.
  local persistent_worker_flag=""
  [[ -z $warm ]] || persistent_worker_flag="--warm"
  [[ -z $attach ]] || persistent_worker_flag="--attach"
  sandbox_check_provider "$persistent_worker_flag"

  [[ -n ${CLAUDE_CODE_OAUTH_TOKEN:-} ]] || sandbox_die "CLAUDE_CODE_OAUTH_TOKEN is unset; run \`claude setup-token\` on the host"
  sandbox_check_token

  [[ -z ${BARBAROSA_PUSH_TOKEN:-} ]] ||
    sandbox_check_secret_line BARBAROSA_PUSH_TOKEN "$BARBAROSA_PUSH_TOKEN"

  PROJECT_ROOT="$(git rev-parse --show-toplevel)"
  PROJECT_NAME="$(basename "$PROJECT_ROOT")"
  WORK_BRANCH="spike/$label"

  # Lima names allow neither underscores nor uppercase, and the label regex
  # permits both. Applied whichever provider is selected, so one label names the
  # same worker everywhere rather than only where the stricter rule bites.
  INSTANCE="$INSTANCE_PREFIX-$(printf '%s' "$label" | tr '[:upper:]_.' '[:lower:]--')"

  # Resolved once into a variable the exit handler reads, rather than dispatched
  # from inside the trap. A trap that dispatches would fail with "command not
  # found" on exactly the path where the provider name was the thing that was
  # wrong, and that is a row which still has to be written.
  ACCOUNT_WORKER="$(sandbox_worker_id)"

  sandbox_preflight "$label" "$task_file"

  # After the preflight, which is where the label is checked against the pattern
  # that makes it safe to put in a path.
  GUEST_OUT_DIR="$GUEST_OUT_ROOT-$label"
  GUEST_RUNNER="$GUEST_RUNNER_ROOT-$label.sh"

  # A reset now happens before the image is built rather than after. The worker
  # holds nothing durable -- the repository is seeded per run and the capture is
  # pulled -- so a build that fails after the delete costs a boot rather than
  # anything the operator wanted kept.
  [[ -n $reset ]] && sandbox_reset_worker
  sandbox_prepare_worker

  # Asked again now that a worker exists, and announced only here. A provider
  # that creates one has no identity to give before this point, and the account
  # naming the machine the run happened on is what makes the row worth reading.
  ACCOUNT_WORKER="$(sandbox_worker_id)"
  echo ">>> Worker: $ACCOUNT_WORKER"

  # Asked rather than assumed, because it differs by provider: Lima appends a
  # .linux or .darwin suffix to the guest home, and a droplet answers with the
  # home of the unprivileged account the session runs as.
  # Single quotes are intentional: $HOME must expand in the guest.
  # shellcheck disable=SC2016
  GUEST_HOME="$(sandbox_ssh 'echo $HOME')"
  GUEST_PROJECT_DIR="$GUEST_HOME/$PROJECT_NAME-$label"

  # Rejoining a run whose launching wrapper is gone. Without this the detached
  # job survives a lost connection but its capture cannot be collected, which
  # makes the property true and useless. Seeding is skipped deliberately: the
  # guest is mid-run against the tree it was given, and re-seeding would move
  # the repository under a live session.
  if [[ -n $attach ]]; then
    local attach_rc=0
    # An attach pointed at a worker that never held this label would otherwise
    # poll for a marker nothing will write, wait out the full timeout, and record
    # WrapperStoppedWatching -- which reads exactly like a run still going.
    sandbox_ssh "test -d '$GUEST_OUT_DIR'" ||
      sandbox_die "no run for '$label' on $ACCOUNT_WORKER; nothing to rejoin"
    # Committing to watch a job this wrapper did not start, so the same default
    # applies as after a launch: if it dies or gives up here, it stopped
    # watching rather than found that nothing ran. ACCOUNT_STARTED_AT stays
    # unset either way — the wrapper that launched the job is the one that knows
    # when, and guessing here would date the run wrongly.
    ACCOUNT_ENDING="WrapperStoppedWatching"
    sandbox_wait_for_spike "$label" || attach_rc=$?
    sandbox_record_ending "$attach_rc"
    sandbox_pull_capture "$out_dir" || sandbox_die "capture was lost; recover it from $GUEST_OUT_DIR with: $(sandbox_shell_hint)"
    sandbox_pull_branch
    return "$attach_rc"
  fi

  sandbox_seed_project

  # Building the image, booting, and evaluating nixpkgs in the guest all happen
  # before the measured interval, but they stagger when the interval starts. A
  # batch that wants its runs live at the same moment warms each worker first.
  if [[ -n $warm ]]; then
    echo ">>> Warm: $ACCOUNT_WORKER ready"
    return 0
  fi

  local run_rc=0
  sandbox_run_spike "$label" "$TASK_FILE_REL" "$model" "$permission_mode" "$max_budget_usd" || run_rc=$?
  sandbox_record_ending "$run_rc"

  sandbox_pull_capture "$out_dir" || sandbox_die "capture was lost; recover it from $GUEST_OUT_DIR with: $(sandbox_shell_hint)"
  sandbox_pull_branch

  return "$run_rc"
}

# The host sees a code, not a reason. A run stopped at its cost ceiling and a
# run that died of an API error both arrive here as a non-zero number, so both
# are recorded as RunCrashed and the code is kept verbatim. Splitting them needs
# a ceiling to have actually fired once, so its code can be read rather than
# assumed.
sandbox_record_ending() {
  local rc="$1"
  ACCOUNT_EXIT_CODE="$rc"
  if [[ $rc -eq 0 ]]; then
    ACCOUNT_ENDING="RunFinished"
  else
    ACCOUNT_ENDING="RunCrashed"
  fi
}

# `claude setup-token` runs an interactive browser flow and prints prose around
# the token, so `$(claude setup-token)` captures the prose too. Only the first
# line of the value crosses to the guest, which turns into a 401 three minutes
# and one VM boot later. These checks reject the mangled shapes here instead.
# Both secrets cross as one line each and are read back in order, so anything
# that changes a value's line count or its edges desynchronises the pair or
# arrives subtly wrong. A carriage return is the one that hides best: it
# survives `read`, is invisible in a terminal, and surfaces as a 401 minutes
# later with nothing to point at.
sandbox_check_secret_line() {
  local name="$1" value="$2"

  [[ $value != *$'\n'* ]] ||
    sandbox_die "$name spans multiple lines; it holds command output rather than a secret"
  [[ $value != *$'\r'* ]] ||
    sandbox_die "$name contains a carriage return; it was captured on a machine using CRLF line endings"
  [[ $value == "${value#[[:space:]]}" && $value == "${value%[[:space:]]}" ]] ||
    sandbox_die "$name has leading or trailing whitespace"
}

sandbox_check_token() {
  local token="$CLAUDE_CODE_OAUTH_TOKEN"

  sandbox_check_secret_line CLAUDE_CODE_OAUTH_TOKEN "$token"
  # An API key here fails as a 401, and the tempting repair -- moving it to
  # ANTHROPIC_API_KEY -- runs the spike on metered credits that never touch the
  # subscription's window. That run bills real money and answers the allowance
  # question with "it never ran out", so it is worth naming exactly.
  [[ $token != sk-ant-api* ]] ||
    sandbox_die "CLAUDE_CODE_OAUTH_TOKEN holds an API key (sk-ant-api…), which the OAuth endpoint rejects.
               Do not move it to ANTHROPIC_API_KEY: that bills metered credits and never trips the
               subscription's rate window, which is the thing S1 exists to measure.
               Mint a subscription token with \`claude setup-token\` (it prints sk-ant-oat…)."

  # Deliberately loose: reject what a mis-capture looks like without pinning a
  # token format that Anthropic can change.
  [[ $token == sk-ant-* && ${#token} -ge 40 ]] ||
    sandbox_die "CLAUDE_CODE_OAUTH_TOKEN does not look like a token (expected sk-ant-… of 40+ chars, got ${#token} chars)"
}

sandbox_preflight() {
  local label="$1" task_file="$2"

  # Rejected here rather than in the guest, where an invalid ref would surface
  # only after an image build and a VM boot.
  [[ $label =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
    sandbox_die "--label must match [A-Za-z0-9][A-Za-z0-9._-]* (it becomes a branch name)"

  [[ -f $task_file ]] || sandbox_die "task file not found: $task_file"

  if [[ -n "$(git -C "$PROJECT_ROOT" status --porcelain --untracked-files=no)" ]]; then
    echo "               the guest only sees committed work; commit or stash first" >&2
    git -C "$PROJECT_ROOT" status --short --untracked-files=no >&2
    sandbox_die "host worktree has uncommitted changes"
  fi

  TASK_FILE_REL="$(realpath --relative-to="$PROJECT_ROOT" "$task_file")"
  git -C "$PROJECT_ROOT" cat-file -e "HEAD:$TASK_FILE_REL" 2>/dev/null ||
    sandbox_die "task file is not committed: $TASK_FILE_REL"

  # A run costs allowance that cannot be recovered, so an existing branch is
  # never silently overwritten.
  if git -C "$PROJECT_ROOT" show-ref --verify --quiet "refs/heads/$WORK_BRANCH"; then
    sandbox_die "branch '$WORK_BRANCH' already exists; pick another --label or delete it"
  fi

  GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-$(git -C "$PROJECT_ROOT" config user.name || true)}"
  GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-$(git -C "$PROJECT_ROOT" config user.email || true)}"
  if [[ -z $GIT_AUTHOR_NAME || -z $GIT_AUTHOR_EMAIL ]]; then
    sandbox_die "set git user.name and user.email, or export GIT_AUTHOR_NAME and GIT_AUTHOR_EMAIL"
  fi
}

lima_build_image() {
  echo ">>> Building worker VM image (slow on first run)"
  local out img=""
  out="$(nix build --no-link --print-out-paths "$PROJECT_ROOT#worker-vm-image")"
  for candidate in "$out/nixos.qcow2" "$out"/*.qcow2 "$out"/*.img; do
    if [[ -f $candidate ]]; then
      img="$candidate"
      break
    fi
  done
  [[ -n $img ]] || sandbox_die "no qcow2 found in $out"
  export SANDBOX_VM_IMAGE="$img"

  # Lima stores the instance config at creation time, so a running instance
  # keeps its original disk no matter what was rebuilt. Without this check an
  # edit to worker.nix would be measured against the previous image.
  mkdir -p "$STATE_DIR"
  local stamp="$STATE_DIR/$INSTANCE.image"
  if [[ -f $stamp && "$(cat "$stamp")" != "$img" ]]; then
    echo ">>> Worker image changed; recreating VM"
    lima_reset_worker
  fi
  printf '%s\n' "$img" >"$stamp"

  # Lima does not expand env references in images.location, so substitute here.
  # Removed by the exit handler, which already owns EXIT for the account row.
  RUNTIME_LIMA_YAML="$(mktemp /tmp/barbarosa-lima-XXXXXX.yaml)"
  sed "s|__SANDBOX_VM_IMAGE__|$SANDBOX_VM_IMAGE|g" "$SANDBOX_LIMA_YAML" >"$RUNTIME_LIMA_YAML"
}

lima_reset_worker() {
  if limactl list -q 2>/dev/null | grep -qx "$INSTANCE"; then
    echo ">>> Deleting VM '$INSTANCE'"
    limactl delete --force "$INSTANCE"
  fi
}

lima_start_vm() {
  if limactl list -q 2>/dev/null | grep -qx "$INSTANCE"; then
    if [[ "$(limactl list -f '{{.Status}}' "$INSTANCE" 2>/dev/null)" != "Running" ]]; then
      echo ">>> Starting VM '$INSTANCE'"
      limactl start "$INSTANCE"
    fi
  else
    echo ">>> Creating VM '$INSTANCE'"
    limactl start --tty=false --name="$INSTANCE" "$RUNTIME_LIMA_YAML"
  fi
}

sandbox_git_ssh() {
  GIT_SSH_COMMAND="$(sandbox_git_ssh_command)" git -C "$PROJECT_ROOT" "$@"
}

sandbox_seed_project() {
  echo ">>> Seeding repository into worker"
  # HEAD is pointed at base so the clone below checks something out; a bare
  # repo otherwise defaults to a branch name nothing was pushed to.
  sandbox_ssh "
    git init -q --bare '$GUEST_PROJECT_DIR.git'
    git -C '$GUEST_PROJECT_DIR.git' symbolic-ref HEAD refs/heads/base
  "

  sandbox_git_ssh push -q --force \
    "$(sandbox_guest_url "$GUEST_PROJECT_DIR.git")" "HEAD:refs/heads/base"

  sandbox_ssh "test -d '$GUEST_PROJECT_DIR/.git'" ||
    sandbox_ssh "git clone -q '$GUEST_PROJECT_DIR.git' '$GUEST_PROJECT_DIR'"

  # The branch is cut here rather than asked of the session, so task text stays
  # free of naming conventions and the fetch below knows what to look for even
  # when the run failed.
  # The credential helper is configured here and holds no secret: it reads the
  # token from the environment of whatever runs git. Writing the token into a
  # remote URL would land it in .git/config, and passing it as `git -c
  # http.extraHeader` would land it in argv. Both break A8 by the back door,
  # which is why the helper exists rather than either shortcut. \$ is escaped so
  # the name survives to the guest instead of expanding here.
  #
  # Bound to github.com rather than configured for every host. An unscoped
  # helper answers any host that asks, so a session pushing to a mistyped
  # remote or following a redirect would hand the installation token to
  # whoever was on the other end. It is the only containment the helper can
  # offer, since the session holds the token in its own environment regardless.
  sandbox_ssh "
    set -euo pipefail
    cd '$GUEST_PROJECT_DIR'
    git fetch -q origin
    git checkout -q -B '$WORK_BRANCH' origin/base
    git config user.name '$GIT_AUTHOR_NAME'
    git config user.email '$GIT_AUTHOR_EMAIL'
    git config credential.https://github.com.helper '!f() { echo username=x-access-token; echo \"password=\$BARBAROSA_PUSH_TOKEN\"; }; f'
  "
}

# The job runs detached from the connection that starts it, and the wrapper
# then waits for it over connections it can lose and remake. A job that dies
# with its SSH session cannot be left running unattended, cannot survive a
# laptop lid, and makes every future resume feature a rewrite rather than an
# addition. Waiting is still the default, so the wrapper's contract is
# unchanged: it returns when the job is done, carrying the job's status.
#
# The exit code crosses back through a file rather than through ssh, because
# the connection that would have carried it is the thing being made
# disposable.
sandbox_run_spike() {
  local label="$1" task_file_rel="$2" model="$3" permission_mode="$4" max_budget_usd="$5"

  # A failed launch has to stop here rather than return. The caller runs this
  # under `|| run_rc=$?`, which suppresses errexit for everything it calls, so
  # falling through would reach the wait — and the wait would find the marker
  # file from the previous run under this label, because clearing that directory
  # is the first thing the launch does and the launch is what just failed. A run
  # that never started would then be recorded as finished, with yesterday's exit
  # code. Dying instead leaves the ending at RunNeverStarted, which is what
  # happened.
  sandbox_launch_spike "$label" "$task_file_rel" "$model" "$permission_mode" "$max_budget_usd" ||
    sandbox_die "could not launch $label on $ACCOUNT_WORKER"
  sandbox_wait_for_spike "$label"
}

# Written as a file rather than passed as a command string: the runner has to
# survive the launching shell, and quoting a multi-line script through ssh,
# setsid and bash -c in one expression is a defect waiting to happen. It sits
# outside GUEST_OUT_DIR because the launcher clears that directory.
sandbox_launch_spike() {
  local label="$1" task_file_rel="$2" model="$3" permission_mode="$4" max_budget_usd="$5"
  local launch_rc=0
  echo ">>> Launching $label on worker (model: $model, mode: $permission_mode)"

  # Checked explicitly, like the launch below it. The caller suppresses errexit
  # for this whole function, so a guest that could not be written to would
  # otherwise go unnoticed and then be launched against a missing or stale
  # runner — which exits 0, because the child is detached, leaving the wrapper
  # polling for a marker nothing will ever write.
  sandbox_ssh "cat > '$GUEST_RUNNER'" <<EOF || return $?
#!/usr/bin/env bash
# Not errexit: the exit code of the run is the payload, so a failing run has to
# reach the marker write rather than abort before it.
set -uo pipefail
cd '$GUEST_PROJECT_DIR'
rc=0
nix run .#spike-run -- \
  --label '$label' \
  --task-file '$task_file_rel' \
  --repo '$GUEST_PROJECT_DIR' \
  --model '$model' \
  --permission-mode '$permission_mode' \
  --max-budget-usd '$max_budget_usd' \
  --out-dir '$GUEST_OUT_DIR' >>'$GUEST_OUT_DIR/run.log' 2>&1 || rc=\$?
# Written last and atomically. A reader that finds this file must be able to
# conclude the run is over, so a half-written code cannot be observable.
printf '%s\n' "\$rc" >'$GUEST_OUT_DIR/.exit_code.tmp'
mv '$GUEST_OUT_DIR/.exit_code.tmp' '$GUEST_OUT_DIR/.exit_code'
EOF

  # The token crosses on stdin and is read into a shell variable in the guest.
  # It never appears in argv, so it stays out of `ps` on the worker, and
  # nothing writes it to disk. That property is what A6 asserts, and
  # spike-audit checks it against a live worker. The detached child inherits
  # the exported variable, so the property survives the change.
  # Two secrets now, one per line, read in the order they are written. The push
  # credential travels exactly as the subscription token does, because A8 is the
  # claim that it inherits that property by being delivered the same way rather
  # than by resembling it. An unset push token still sends its line, so the
  # second read cannot consume something that was never meant for it.
  printf '%s\n%s\n' "$CLAUDE_CODE_OAUTH_TOKEN" "${BARBAROSA_PUSH_TOKEN:-}" |
    sandbox_ssh "
      set -euo pipefail
      IFS= read -r CLAUDE_CODE_OAUTH_TOKEN
      IFS= read -r BARBAROSA_PUSH_TOKEN || BARBAROSA_PUSH_TOKEN=''
      export CLAUDE_CODE_OAUTH_TOKEN BARBAROSA_PUSH_TOKEN
      # Per label, for the same reason the guest paths are. Concurrent runs on
      # one droplet share an account and therefore a home, so they would
      # otherwise write one .claude directory's config, history and project
      # entries over each other.
      export CLAUDE_CONFIG_DIR='$GUEST_HOME/.claude-$label'
      rm -rf '$GUEST_OUT_DIR'
      mkdir -p '$GUEST_OUT_DIR'
      # setsid detaches into a new session, so the runner has no controlling
      # terminal to be hung up on when sshd reaps this one. Redirecting all
      # three streams is what lets the ssh command return instead of waiting on
      # a pipe the child still holds open.
      setsid bash '$GUEST_RUNNER' </dev/null >/dev/null 2>&1 &
      # Long enough for setsid to fork; the wait loop tolerates it not having
      # started, so this only keeps the common case quiet.
      sleep 1
    "
  # ssh's status, not the pipeline's. The guest stops reading once it has both
  # secrets, so printf can take SIGPIPE while ssh goes on to launch the job and
  # exit 0 -- and under pipefail the pipeline would then report 141. Reading that
  # as a failed launch would record RunNeverStarted for a job that is live on the
  # worker, which is the one lie this account exists to prevent.
  launch_rc="${PIPESTATUS[1]}"
  [[ $launch_rc -eq 0 ]] || return "$launch_rc"

  # Recorded only once the guest has the job, so a launch that failed leaves
  # both of these unset and the run is accounted for as one that never
  # started. The host's clock rather than the guest's: spike-run stamps its own
  # start minutes later on a cold worker, and not at all when the guest never
  # gets that far, while "did a job start after the lid closed" is a question
  # about this instant.
  ACCOUNT_STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  # From here the run outlives this wrapper, so the truthful default becomes
  # that the wrapper stopped watching rather than that nothing ran. Without it a
  # SIGTERM before the marker appears would record RunNeverStarted over a start
  # time, which is a row that contradicts itself. sandbox_record_ending replaces
  # it the moment a real outcome is known.
  ACCOUNT_ENDING="WrapperStoppedWatching"
}

# Polls for the marker over a fresh connection each time. Every failure here is
# treated as "not finished yet" rather than as an error, because a refused or
# dropped connection is the case this design exists to survive.
sandbox_wait_for_spike() {
  local label="$1"
  local interval="${SANDBOX_POLL_INTERVAL:-10}"
  local code=""
  # Wall clock rather than the sum of the sleeps. Each poll is a round trip, and
  # over the internet those add up to a figure the operator would read as the
  # job's duration when it is only the part spent asleep.
  local started_waiting waited=0
  started_waiting="$(date +%s)"

  echo ">>> Waiting for $label (detached; polling every ${interval}s)"

  while true; do
    code="$(sandbox_ssh "cat '$GUEST_OUT_DIR/.exit_code' 2>/dev/null" 2>/dev/null || true)"
    waited=$(($(date +%s) - started_waiting))
    if [[ $code =~ ^[0-9]+$ ]]; then
      echo ">>> $label finished after ${waited}s with exit code $code"
      return "$code"
    fi

    if [[ $waited -ge $SANDBOX_RUN_TIMEOUT ]]; then
      # Both callers set this before waiting, and setting it again costs
      # nothing next to a row whose ending contradicts its own detail. The job
      # is detached, so expiring here bounds the watching rather than the run.
      ACCOUNT_ENDING="WrapperStoppedWatching"
      sandbox_die "job did not finish within ${SANDBOX_RUN_TIMEOUT}s; it may still be running. Inspect with: $(sandbox_shell_hint), and recover from $GUEST_OUT_DIR"
    fi

    sleep "$interval"
  done
}

sandbox_pull_capture() {
  local out_dir="$1"
  echo ">>> Retrieving capture from worker"

  local staging
  staging="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '$staging'" RETURN

  sandbox_ssh "tar -C '$GUEST_OUT_DIR' -cf - ." | tar -C "$staging" -xf - || return 1
  [[ -f "$staging/ledger.jsonl" ]] || return 1

  mkdir -p "$out_dir/runs"
  # Concurrent wrappers append here, and rows run to several kilobytes, so a
  # bare >> interleaves them into corruption.
  flock "$out_dir/.ledger.lock" cat "$staging/ledger.jsonl" >>"$out_dir/ledger.jsonl"
  if [[ -d "$staging/runs" ]]; then
    find "$staging/runs" -mindepth 1 -maxdepth 1 -exec mv -t "$out_dir/runs" {} +
  fi
  echo ">>> Ledger row appended to $out_dir/ledger.jsonl"
}

sandbox_pull_branch() {
  # Each run fetches a different branch, but every fetch writes the one shared
  # FETCH_HEAD in this repository. The transfer is local and quick, so
  # serializing costs nothing worth measuring. The lock is held on a descriptor
  # rather than passed to flock as a command, since the fetch runs through a
  # shell function.
  local rc=0
  (
    flock 9
    sandbox_git_ssh fetch -q "$(sandbox_guest_url "$GUEST_PROJECT_DIR")" "+$WORK_BRANCH:$WORK_BRANCH"
  ) 9>"$STATE_DIR/$PROJECT_NAME-fetch.lock" || rc=$?

  if [[ $rc -ne 0 ]]; then
    echo "warning: could not fetch '$WORK_BRANCH' from the worker" >&2
    # ACCOUNT_COMMITS stays unset, so the account says the branch never came
    # back rather than that it came back empty. Those are different outcomes.
    return
  fi

  # The branch exists whether or not the session committed, so count rather
  # than trust the fetch succeeding.
  local commits
  commits="$(git -C "$PROJECT_ROOT" rev-list --count "HEAD..$WORK_BRANCH" 2>/dev/null || echo 0)"
  ACCOUNT_COMMITS="$commits"
  if [[ $commits == 0 ]]; then
    echo ">>> Session committed nothing; branch '$WORK_BRANCH' matches HEAD" >&2
  else
    echo ">>> $commits commit(s) on '$WORK_BRANCH' (review: git log HEAD..$WORK_BRANCH)"
  fi
}
