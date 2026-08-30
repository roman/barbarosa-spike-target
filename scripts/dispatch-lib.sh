#!/usr/bin/env bash
# shellcheck shell=bash
#
# Starts a job on a machine that is not this one, and stops caring what happens
# to it.
#
# This is the half of a run that still belongs on the laptop, and it is
# deliberately the short half. It ends once a droplet has told it the job is
# under way — after that, booting a worker, waiting out a session, collecting
# what it wrote, and destroying both machines all happen without this one, and
# the lid can close over them.
#
# One orchestrator per job. It is created here, it runs that job, and it deletes
# itself. Reuse between jobs was considered and cut: it needs a queue, and
# docs/developer/job-model-decisions.md rejected queueing in favour of admission
# control over a pool of workers. The machine worth keeping warm there is the
# worker with its object store, not this one.
#
# The result comes back from the target repository rather than from the droplet,
# because the droplet is gone by then. `--collect` fetches it.
#
# Expected env (set by the user):
#   CLAUDE_CODE_OAUTH_TOKEN    from `claude setup-token`
#   BARBAROSA_PUSH_TOKEN       from spike-push-token. It expires in an hour,
#                              so mint it per dispatch.
#   DIGITALOCEAN_ACCESS_TOKEN  handed to the orchestrator so it can make a
#                              worker and delete itself. The value, not a
#                              wrapper that supplies one: a wrapper cannot
#                              travel to a droplet.
#   BARBAROSA_TARGET_REPO      https URL the branch and the account are pushed
#                              to
#   BARBAROSA_ORCHESTRATOR_IMAGE     image id the orchestrator and its worker
#                                    boot from
#   BARBAROSA_ORCHESTRATOR_SSH_KEYS  the operator's DigitalOcean key ids, which
#                                    is how this laptop reaches the orchestrator

DISPATCH_TAG="${BARBAROSA_ORCHESTRATOR_TAG:-barbarosa-orchestrator}"
DISPATCH_USER="worker"
DISPATCH_REGION="${BARBAROSA_ORCHESTRATOR_REGION:-sfo3}"
DISPATCH_SIZE="${BARBAROSA_ORCHESTRATOR_SIZE:-s-1vcpu-2gb}"
DISPATCH_BOOT_TIMEOUT="${BARBAROSA_ORCHESTRATOR_BOOT_TIMEOUT:-300}"

# How long to wait for the orchestrator to say it reached the point of working.
# It has to evaluate this flake and substitute a closure first, on a machine
# with one core, so this is minutes rather than seconds.
DISPATCH_START_TIMEOUT="${BARBAROSA_ORCHESTRATOR_START_TIMEOUT:-600}"

DISPATCH_CREDENTIAL_LIFE=3600
DISPATCH_COLLECTION_RESERVE=120

# The options that check the orchestrator against the key this laptop chose for
# it. Empty until a droplet has been created.
declare -a DISPATCH_SSH_VERIFY=(
  -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null
  -o GlobalKnownHostsFile=/dev/null
)
DISPATCH_SSH_COMMON="-o LogLevel=ERROR -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=3"

DISPATCH_ADDRESS=""
DISPATCH_DROPLET_ID=""
DISPATCH_SSH_KEY_ID=""

# Everything this laptop holds for one dispatch: the orchestrator's host key,
# the key it reaches its worker with, and the user-data that carries the first
# of those.
#
# Kept for as long as the droplet is, rather than for as long as this process
# is. The host key is the only thing that can establish which machine is the
# orchestrator, and a dispatch that dies holding the only copy leaves a droplet
# that is running, findable by tag, reachable with the operator's own key, and
# impossible to verify -- so the only safe recourse left is to destroy it
# without looking at it. That happened once.
#
# One directory per label, written once and read only to open a connection.
# `--collect` removes the ones whose droplet has gone.
DISPATCH_STATE_ROOT="${XDG_STATE_HOME:-$HOME/.local/state}/barbarosa/dispatch"
DISPATCH_KEY_DIR=""
DISPATCH_LOCAL_WATCHDOG_PID=""

dispatch_usage() {
  cat <<'EOF'
Usage: spike-dispatch --label L --task-file F --model M --permission-mode P
                      --max-budget-usd N --max-cloud-seconds N
                      [--target-repo URL]
       spike-dispatch --collect [--target-repo URL]

Starts one job on an orchestrator droplet and returns once that droplet says
the job is under way. The laptop is not needed again until there is something
to read.

Required for a dispatch:
  --label            Names the run, its branch and its account row.
  --task-file        Prompt file, as a path inside this repository. It must be
                     committed: the orchestrator sees the pushed tree.
  --model            Model to run (e.g. sonnet, opus).
  --permission-mode  Passed through to claude on the worker.
  --max-budget-usd   Ceiling on what the run may spend.
  --max-cloud-seconds
                     Maximum worker runtime. Reaching it stops the worker and
                     records CloudCostCeilingReached in the run account.
  --target-repo      Where the branch and the account are pushed
                     (default: $BARBAROSA_TARGET_REPO). The droplet is deleted
                     when the job ends, so a result that is only on it is one
                     that was thrown away.

Other modes:
  --collect          Fetch every branch and account row that has been pushed,
                     into refs/barbarosa/* in this repository, and report any
                     droplet still running. Reads the target repository and
                     creates nothing.

Requires CLAUDE_CODE_OAUTH_TOKEN, DIGITALOCEAN_ACCESS_TOKEN, and
BARBAROSA_PUSH_TOKEN for the result to reach the target repository. All three
cross to the orchestrator on stdin, so none reaches a command line.

A droplet that outlives its job bills by the hour. Every one is tagged:

  doctl compute droplet list --tag-name barbarosa-orchestrator
  doctl compute droplet list --tag-name barbarosa-worker
EOF
}

dispatch_die() {
  echo "spike-dispatch: $1" >&2
  exit 2
}

# Said once, at the point the orchestrator is known to be answering, because
# that is the last moment this laptop can offer a way back to it. Everything
# after this either works or leaves a droplet to look at.
dispatch_announce_access() {
  echo ">>> To look at it:  ssh -o UserKnownHostsFile=$DISPATCH_KEY_DIR/known_hosts \\"
  echo "                        -o StrictHostKeyChecking=yes $DISPATCH_USER@$DISPATCH_ADDRESS"
}

# --- Reaching the orchestrator -----------------------------------------------

dispatch_ssh() {
  # shellcheck disable=SC2086  # a fixed option list, deliberately word-split
  ssh -T $DISPATCH_SSH_COMMON "${DISPATCH_SSH_VERIFY[@]}" \
    "$DISPATCH_USER@$DISPATCH_ADDRESS" "$@"
}

dispatch_git_ssh_command() {
  printf 'ssh %s' "$DISPATCH_SSH_COMMON"
  printf ' %q' "${DISPATCH_SSH_VERIFY[@]}"
}

# An orchestrator answers as an unprivileged account with the toolchain a job
# needs. The uid is part of the question for the reason it is on a worker:
# connecting as root succeeds and everything works until Claude Code refuses
# bypassPermissions, with nothing to point at.
dispatch_probe() {
  # shellcheck disable=SC2016  # the uid wanted is the droplet's
  dispatch_ssh '[ "$(id -u)" -ne 0 ] && command -v nix git curl cloud-deadline >/dev/null'
}

# --- Creating the orchestrator -----------------------------------------------

# The key the orchestrator uses to reach the worker it creates.
#
# It cannot use the operator's: that key's private half is on this laptop, which
# is the machine the whole exercise is about not needing. So one is minted per
# dispatch, registered with DigitalOcean so it lands on the worker, and deleted
# by the orchestrator on its way out.
#
# Prints the key's numeric id, which is both what DigitalOcean puts on a worker
# and what deletes the key later.
dispatch_register_worker_key() {
  local key="$DISPATCH_KEY_DIR/worker_key"

  ssh-keygen -q -t ed25519 -N '' -C "$DISPATCH_NAME-worker" -f "$key" ||
    dispatch_die "could not generate the key the orchestrator reaches its worker with"

  # Named for the droplet, which is named for the label, so a key an orchestrator
  # failed to delete says which run left it.
  doctl compute ssh-key import "$DISPATCH_NAME-worker" \
    --public-key-file "$key.pub" --format ID --no-header ||
    dispatch_die "could not register the key the orchestrator reaches its worker with"
}

# Keys left by an orchestrator that never got to delete its own. They are
# registered against the account rather than against a droplet, so nothing else
# ever takes them away, and each one opens the workers of a run that is over.
#
# Reported rather than deleted. A key whose droplet is still running is in use,
# and this laptop cannot always tell which is which.
dispatch_report_stale_keys() {
  local stale
  stale="$(doctl compute ssh-key list --format Name --no-header |
    grep -c "^$DISPATCH_TAG-.*-worker$" || true)"
  [[ ${stale:-0} -le 1 ]] || {
    echo ">>> $stale worker keys are registered. Ones whose run is over can go:" >&2
    echo "        doctl compute ssh-key list | grep -- -worker" >&2
  }
}

dispatch_create_orchestrator() {
  [[ -n ${BARBAROSA_ORCHESTRATOR_IMAGE:-} ]] ||
    dispatch_die "creating an orchestrator needs BARBAROSA_ORCHESTRATOR_IMAGE, the id of the worker image (\`doctl compute image list-user\`)"
  [[ -n ${BARBAROSA_ORCHESTRATOR_SSH_KEYS:-} ]] ||
    dispatch_die "creating an orchestrator needs BARBAROSA_ORCHESTRATOR_SSH_KEYS, the ids of the keys this laptop reaches it with (\`doctl compute ssh-key list\`)"

  # DigitalOcean lets two droplets share a name, so one left by an earlier run
  # under this label cannot be told from the one about to be created. Creating
  # beside it would leave this driving whichever the listing returned first, and
  # the other billing unnoticed.
  local leftover
  leftover="$(droplet_find "$DISPATCH_TAG" "$DISPATCH_NAME")" ||
    dispatch_die "could not list droplets tagged $DISPATCH_TAG, so whether one is already running under '$DISPATCH_NAME' is unknown; creating one now could leave a second beside it"
  [[ -z $leftover ]] ||
    dispatch_die "a droplet named '$DISPATCH_NAME' is already running (id ${leftover%% *}), left by an earlier dispatch of this label. Destroy it with \`doctl compute droplet delete ${leftover%% *} --force\`, or dispatch under another label"

  # Cleared rather than added to. There is no droplet under this name -- the
  # check above just said so -- so anything here describes a machine that is
  # gone, and a stale host key pins the wrong one.
  rm -rf "$DISPATCH_KEY_DIR"
  # umask rather than `mkdir -m`, which sets the mode on the last component
  # alone and leaves every level above it at whatever the ambient umask says.
  # All of them lead to two private keys: one that identifies the orchestrator,
  # and one that opens every worker it makes.
  local previous_umask
  previous_umask="$(umask)"
  umask 077
  mkdir -p "$DISPATCH_KEY_DIR"
  umask "$previous_umask"

  droplet_write_host_key "$DISPATCH_KEY_DIR" "$DISPATCH_NAME" ||
    dispatch_die "could not generate a host key for the orchestrator"

  DISPATCH_SSH_KEY_ID="$(dispatch_register_worker_key)"

  echo ">>> Creating orchestrator '$DISPATCH_NAME' ($DISPATCH_SIZE in $DISPATCH_REGION)"
  local create_rc=0
  DISPATCH_CREATE_RESOLVED="$DISPATCH_KEY_DIR/create-resolved"
  rm -f "$DISPATCH_CREATE_RESOLVED"
  dispatch_start_local_cloud_watchdog
  doctl compute droplet create "$DISPATCH_NAME" \
    --image "$BARBAROSA_ORCHESTRATOR_IMAGE" \
    --size "$DISPATCH_SIZE" \
    --region "$DISPATCH_REGION" \
    --ssh-keys "$BARBAROSA_ORCHESTRATOR_SSH_KEYS" \
    --tag-name "$DISPATCH_TAG" \
    --user-data-file "$DISPATCH_KEY_DIR/user-data.json" \
    --wait >/dev/null || create_rc=$?
  : >"$DISPATCH_CREATE_RESOLVED"

  # Read back from a listing whether or not the create reported success. Losing
  # the wait does not undo the machine, and a droplet that exists without being
  # named here is one nothing will ever destroy.
  local found="" id="" address=""
  found="$(droplet_find "$DISPATCH_TAG" "$DISPATCH_NAME")" ||
    dispatch_die "created a droplet named '$DISPATCH_NAME' but could not list droplets tagged $DISPATCH_TAG to find it, so it is running and nothing here will destroy it. Find it with \`doctl compute droplet list --tag-name $DISPATCH_TAG\`"
  # Split with read rather than by trimming: command substitution eats the
  # trailing space of a droplet that has no address yet, which would otherwise
  # leave the id standing in for one.
  read -r id address <<<"$found" || true
  [[ -z $id ]] || DISPATCH_DROPLET_ID="$id"

  [[ $create_rc -eq 0 ]] ||
    dispatch_die "could not create an orchestrator from image $BARBAROSA_ORCHESTRATOR_IMAGE (doctl exited $create_rc)"
  [[ -n $id ]] ||
    dispatch_die "doctl reported creating a droplet named '$DISPATCH_NAME' but no droplet by that name is tagged $DISPATCH_TAG"
  [[ -n $address ]] ||
    dispatch_die "orchestrator $id has no public address. It is running and billing: \`doctl compute droplet delete $id --force\`"

  DISPATCH_ADDRESS="$address"
  droplet_pin_host_key "$DISPATCH_KEY_DIR" "$address" DISPATCH_SSH_VERIFY ||
    dispatch_die "could not pin the orchestrator's host key, so nothing would establish that the machine answering is droplet $id. It is running and billing: \`doctl compute droplet delete $id --force\`"

  droplet_await_answer "$DISPATCH_USER@$address to answer as an orchestrator" \
    "$DISPATCH_BOOT_TIMEOUT" 5 dispatch_probe ||
    dispatch_die "orchestrator $id did not answer within ${DISPATCH_BOOT_TIMEOUT}s; it presented a host key other than the one it was given, or booted something other than the worker image. It is running and billing: \`doctl compute droplet delete $id --force\`"

  echo ">>> Orchestrator $id is up at $address"
  dispatch_announce_access
}

# --- Handing it the work -----------------------------------------------------

dispatch_start_local_cloud_watchdog() {
  local remaining found id
  remaining="$((DISPATCH_CLOUD_DEADLINE_EPOCH - $(date +%s)))"
  [[ $remaining -gt 0 ]] || remaining=0
  (
    sleep "$remaining"
    while true; do
      found="$(droplet_find "$DISPATCH_TAG" "$DISPATCH_NAME")" || {
        sleep 10
        continue
      }
      if [[ -z $found ]]; then
        [[ -f $DISPATCH_CREATE_RESOLVED ]] && break
        sleep 10
        continue
      fi
      id="${found%% *}"
      doctl compute droplet delete "$id" --force >/dev/null 2>&1 || true
      sleep 10
    done
  ) </dev/null >/dev/null 2>&1 &
  DISPATCH_LOCAL_WATCHDOG_PID="$!"
}

dispatch_cancel_local_cloud_watchdog() {
  [[ -n $DISPATCH_LOCAL_WATCHDOG_PID ]] || return 0
  kill "$DISPATCH_LOCAL_WATCHDOG_PID" 2>/dev/null || true
  wait "$DISPATCH_LOCAL_WATCHDOG_PID" 2>/dev/null || true
  DISPATCH_LOCAL_WATCHDOG_PID=""
  rm -f "${DISPATCH_CREATE_RESOLVED:-}"
}

dispatch_start_cloud_watchdog() {
  local worker_name
  worker_name="barbarosa-worker-$(printf '%s' "$1" | tr '[:upper:]_.' '[:lower:]--')"
  printf '%s\n' "$DIGITALOCEAN_ACCESS_TOKEN" |
    dispatch_ssh "
      set -euo pipefail
      IFS= read -r DIGITALOCEAN_ACCESS_TOKEN
      export DIGITALOCEAN_ACCESS_TOKEN
      setsid cloud-deadline \
        --own-id $(printf %q "$DISPATCH_DROPLET_ID") \
        --worker-name $(printf %q "$worker_name") \
        --deadline-epoch $(printf %q "$DISPATCH_CLOUD_DEADLINE_EPOCH") \
        </dev/null >>$(printf %q "$DISPATCH_LOG.deadline") 2>&1 &
      sleep 2
    " || dispatch_die "could not arm the cloud deadline on orchestrator $DISPATCH_DROPLET_ID. The local deadline remains armed"
  dispatch_cancel_local_cloud_watchdog
}

# The private key the orchestrator reaches its worker with, on stdin rather than
# by file copy: a copy puts the path in argv and the key in whatever recorded
# the command.
dispatch_give_worker_key() {
  dispatch_ssh "
    set -euo pipefail
    umask 077
    install -d -m 0700 \"\$HOME/.ssh\"
    cat >\"\$HOME/.ssh/id_ed25519\"
  " <"$DISPATCH_KEY_DIR/worker_key" ||
    dispatch_die "could not give orchestrator $DISPATCH_DROPLET_ID the key it reaches its worker with"
}

# The repository, as a git push into a bare repo on the orchestrator and a clone
# beside it. The same shape spike-sandbox uses to reach a worker, and for the
# same reason: nothing is mounted, so the project travels as a push.
dispatch_seed_project() {
  local bare="$DISPATCH_REMOTE_DIR.git"

  echo ">>> Seeding repository into the orchestrator"
  dispatch_ssh "
    set -euo pipefail
    git init -q --bare $(printf %q "$bare")
    git -C $(printf %q "$bare") symbolic-ref HEAD refs/heads/base
  " || dispatch_die "could not create the bare repository on orchestrator $DISPATCH_DROPLET_ID"

  GIT_SSH_COMMAND="$(dispatch_git_ssh_command)" \
    git -C "$PROJECT_ROOT" push -q --force \
    "$DISPATCH_USER@$DISPATCH_ADDRESS:$bare" "HEAD:refs/heads/base" ||
    dispatch_die "could not push the repository to orchestrator $DISPATCH_DROPLET_ID"

  # Every interpolated value is quoted with %q. A git author name carrying an
  # apostrophe would otherwise end the quoting and run the rest as shell, in the
  # process that is about to hold all three tokens.
  dispatch_ssh "
    set -euo pipefail
    git clone -q $(printf %q "$bare") $(printf %q "$DISPATCH_REMOTE_DIR")
    cd $(printf %q "$DISPATCH_REMOTE_DIR")
    git config user.name $(printf %q "$GIT_AUTHOR_NAME")
    git config user.email $(printf %q "$GIT_AUTHOR_EMAIL")
    git config credential.https://github.com.helper '!f() { echo username=x-access-token; echo \"password=\$BARBAROSA_PUSH_TOKEN\"; }; f'
  " || dispatch_die "could not clone the repository on orchestrator $DISPATCH_DROPLET_ID"
}

# The orchestrator's closure, built while this dispatch is still watching.
#
# Detaching `nix run` instead would put an evaluation and a build -- minutes of
# them, on one core -- on the far side of the last connection that can report
# anything. A failure there writes to a log on a droplet and nothing else: the
# dispatch waits out its timeout and says the job never started, which is true
# and says nothing about why. Building here costs the same minutes and turns
# every one of those failures into output the operator is looking at.
#
# It also leaves the detached process as a store path rather than a build, which
# is what spike-sandbox already does on a worker: what survives the connection
# is a script, not a toolchain.
dispatch_build_orchestrator() {
  echo ">>> Building the orchestrator on the droplet (one core, minutes)"

  ORCHESTRATOR_BIN="$(dispatch_ssh "
    set -euo pipefail
    cd $(printf %q "$DISPATCH_REMOTE_DIR")
    nix build --no-link --print-out-paths .#spike-orchestrate
  ")" ||
    dispatch_die "could not build spike-orchestrate on droplet $DISPATCH_DROPLET_ID. It is running and billing: \`doctl compute droplet delete $DISPATCH_DROPLET_ID --force\`"

  [[ -n $ORCHESTRATOR_BIN ]] ||
    dispatch_die "building spike-orchestrate on droplet $DISPATCH_DROPLET_ID produced no store path"

  echo ">>> Built $ORCHESTRATOR_BIN"
}

# The orchestrator, detached from the connection that starts it. It has to
# survive this connection closing, because this connection closing is the whole
# point.
dispatch_start_orchestrator() {
  local label="$1" task_file_rel="$2" model="$3" permission_mode="$4"
  local max_budget_usd="$5" cloud_deadline_epoch="$6"

  echo ">>> Starting the job on orchestrator $DISPATCH_DROPLET_ID"

  # Written as a file rather than passed as a command string, for the reason
  # sandbox_launch_spike gives: quoting a multi-line script through ssh, setsid
  # and bash -c in one expression is a defect waiting to happen.
  #
  # It records how the orchestrator ended. A process that dies out here leaves
  # nothing else behind, and the first version of this launch exited silently
  # with an empty log, which told the operator only that the job never started.
  dispatch_ssh "cat > $(printf %q "$DISPATCH_RUNNER")" <<EOF || dispatch_die "could not write the runner to orchestrator $DISPATCH_DROPLET_ID, which is running and billing: \`doctl compute droplet delete $DISPATCH_DROPLET_ID --force\`"
#!/usr/bin/env bash
# Not errexit: how the orchestrator ended is the thing being recorded, so a
# failure has to reach the line below rather than abort before it.
set -uo pipefail
rc=0
$(printf %q "$ORCHESTRATOR_BIN/bin/spike-orchestrate") \\
  --repo $(printf %q "$DISPATCH_REMOTE_DIR") \\
  --label $(printf %q "$label") \\
  --task-file $(printf %q "$task_file_rel") \\
  --model $(printf %q "$model") \\
  --permission-mode $(printf %q "$permission_mode") \\
  --max-budget-usd $(printf %q "$max_budget_usd") \\
  --cloud-deadline-epoch $(printf %q "$cloud_deadline_epoch") \\
  --target-repo $(printf %q "$DISPATCH_TARGET_REPO") \\
  --started-marker $(printf %q "$DISPATCH_STARTED_MARKER") || rc=\$?
printf 'spike-orchestrate exited %s\\n' "\$rc"
EOF

  # Three secrets, one line each, read by the shell on the far side and put into
  # the environment the detached process inherits.
  #
  # The reading happens there rather than inside the orchestrator, and that is
  # not a style choice. A background job in a non-interactive shell has its
  # stdin redirected from /dev/null before any explicit redirection, so a
  # detached process cannot read what was piped to the connection that started
  # it: it gets EOF. spike-sandbox hands its two secrets to a detached job this
  # way for the same reason.
  #
  # Nothing reaches argv on either side. The environment is the channel A6
  # examined and accepted.
  local rc=0
  printf '%s\n%s\n%s\n' \
    "$CLAUDE_CODE_OAUTH_TOKEN" "$DIGITALOCEAN_ACCESS_TOKEN" "${BARBAROSA_PUSH_TOKEN:-}" |
    dispatch_ssh "
      set -euo pipefail
      IFS= read -r CLAUDE_CODE_OAUTH_TOKEN
      IFS= read -r DIGITALOCEAN_ACCESS_TOKEN
      # An absent push token still sends its line, so this read cannot consume
      # something meant for another.
      IFS= read -r BARBAROSA_PUSH_TOKEN || BARBAROSA_PUSH_TOKEN=''
      export CLAUDE_CODE_OAUTH_TOKEN DIGITALOCEAN_ACCESS_TOKEN BARBAROSA_PUSH_TOKEN
      # The same id in both. It is what DigitalOcean puts on a worker, and it is
      # what the orchestrator deletes on its way out.
      export ORCHESTRATE_SSH_KEY_ID=$(printf %q "$DISPATCH_SSH_KEY_ID")
      export SANDBOX_DROPLET_IMAGE=$(printf %q "$BARBAROSA_ORCHESTRATOR_IMAGE")
      export SANDBOX_DROPLET_SSH_KEYS=$(printf %q "$DISPATCH_SSH_KEY_ID")
      # All three streams redirected, which is what lets this ssh command return
      # instead of waiting on a pipe the child still holds open.
      setsid bash $(printf %q "$DISPATCH_RUNNER") \
        </dev/null >>$(printf %q "$DISPATCH_LOG") 2>&1 &
      # Long enough for setsid to fork. Waiting for the marker is what actually
      # establishes it started.
      sleep 2
    " || rc="${PIPESTATUS[1]}"

  # ssh's status rather than the pipeline's, and captured in the `||` arm
  # because errexit would otherwise end this process on the pipeline itself and
  # the operator would be told nothing. The far side stops reading once it has
  # all three secrets, so printf can take SIGPIPE while ssh goes on to start the
  # job and exit 0.
  [[ $rc -eq 0 ]] ||
    dispatch_die "could not start the job on orchestrator $DISPATCH_DROPLET_ID, which is running and billing: \`doctl compute droplet delete $DISPATCH_DROPLET_ID --force\`"
}

# Waiting for the orchestrator to say it reached the point of working.
#
# Without this the dispatch reports success on the strength of setsid having
# forked. `nix run` has to evaluate this flake and substitute a closure first,
# and an evaluation error, a full disk or no network all leave a droplet up, no
# job running, and a laptop being told it can close the lid.
dispatch_await_start() {
  local started waited=0
  started="$(date +%s)"
  echo ">>> Waiting for the job to start (evaluating the flake on one core)"

  until dispatch_ssh "test -f $(printf %q "$DISPATCH_STARTED_MARKER")" 2>/dev/null; do
    waited=$(($(date +%s) - started))
    if [[ $waited -ge $DISPATCH_START_TIMEOUT ]]; then
      echo ">>> The last of $DISPATCH_LOG:" >&2
      dispatch_ssh "tail -20 $(printf %q "$DISPATCH_LOG")" >&2 || true
      dispatch_die "orchestrator $DISPATCH_DROPLET_ID did not start the job within ${DISPATCH_START_TIMEOUT}s. It is running and billing: \`doctl compute droplet delete $DISPATCH_DROPLET_ID --force\`"
    fi
    sleep 5
  done

  echo ">>> Job started after ${waited}s"
}

# --- Collecting --------------------------------------------------------------

# Everything that has been pushed, into refs this repository can read.
#
# Under refs/barbarosa/ rather than as branches, because these are results
# rather than work in progress: a reader wants to look at them, and a checkout
# that made one the current branch would invite committing on top of the
# evidence.
dispatch_collect() {
  echo ">>> Fetching from $DISPATCH_TARGET_REPO"
  git -C "$PROJECT_ROOT" fetch -q --prune "$DISPATCH_TARGET_REPO" \
    "+refs/heads/barbarosa/*:refs/barbarosa/*" ||
    dispatch_die "could not fetch from $DISPATCH_TARGET_REPO"

  local refs
  refs="$(git -C "$PROJECT_ROOT" for-each-ref --format='%(refname:short)' refs/barbarosa/)"
  if [[ -z $refs ]]; then
    echo ">>> Nothing has been pushed yet"
  else
    printf '%s\n' "$refs" | sed 's/^/    /'
    echo ">>> Accounts:   git show refs/barbarosa/account/<label>:account.jsonl"
    echo ">>> Work:       git log HEAD..refs/barbarosa/work/<label>"
  fi

  dispatch_report_running
  dispatch_forget_gone_droplets
}

# The host key of a droplet that no longer exists identifies nothing. Removing
# it here rather than at the end of a dispatch is what lets it survive a
# dispatch that died: this is the first moment anything asks DigitalOcean
# whether the machine is still there.
dispatch_forget_gone_droplets() {
  [[ -d $DISPATCH_STATE_ROOT ]] || return 0

  local running dir name forgotten=0
  running="$(doctl compute droplet list --tag-name "$DISPATCH_TAG" \
    --format Name --no-header)" || {
    echo ">>> Could not ask which orchestrators are running, so no host key was removed" >&2
    return 0
  }

  for dir in "$DISPATCH_STATE_ROOT"/*; do
    [[ -d $dir ]] || continue
    name="$(basename "$dir")"
    grep -qxF "$name" <<<"$running" && continue
    rm -rf "$dir"
    forgotten=$((forgotten + 1))
  done

  [[ $forgotten -eq 0 ]] ||
    echo ">>> Forgot the host keys of $forgotten droplet(s) that no longer exist"
}

# Droplets still up, which is the question an operator coming back to a laptop
# actually has. Reported rather than destroyed: one of them may be a job that is
# still going.
dispatch_report_running() {
  local tag listing
  for tag in "$DISPATCH_TAG" barbarosa-worker; do
    listing="$(doctl compute droplet list --tag-name "$tag" \
      --format ID,Name,Status --no-header)" || {
      echo ">>> Could not list droplets tagged $tag" >&2
      continue
    }
    [[ -n $listing ]] || continue
    echo ">>> Still running, tagged $tag:"
    printf '%s\n' "$listing" | sed 's/^/    /'
    echo "    Destroy one with: doctl compute droplet delete <id> --force"
  done
}

# --- Preflight ---------------------------------------------------------------

dispatch_preflight() {
  local label="$1" task_file="$2"

  [[ $label =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
    dispatch_die "--label must match [A-Za-z0-9][A-Za-z0-9._-]* (it becomes a branch name)"

  [[ -f $task_file ]] || dispatch_die "task file not found: $task_file"

  # The orchestrator sees the pushed tree, and the worker sees what the
  # orchestrator pushes on to it. An uncommitted change is invisible at both
  # removes, and finding that out costs a boot at each.
  if [[ -n "$(git -C "$PROJECT_ROOT" status --porcelain --untracked-files=no)" ]]; then
    echo "               the orchestrator only sees committed work; commit or stash first" >&2
    git -C "$PROJECT_ROOT" status --short --untracked-files=no >&2
    dispatch_die "host worktree has uncommitted changes"
  fi

  TASK_FILE_REL="$(realpath --relative-to="$PROJECT_ROOT" "$task_file")"
  git -C "$PROJECT_ROOT" cat-file -e "HEAD:$TASK_FILE_REL" 2>/dev/null ||
    dispatch_die "task file is not committed: $TASK_FILE_REL"

  GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-$(git -C "$PROJECT_ROOT" config user.name || true)}"
  GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-$(git -C "$PROJECT_ROOT" config user.email || true)}"
  if [[ -z $GIT_AUTHOR_NAME || -z $GIT_AUTHOR_EMAIL ]]; then
    dispatch_die "set git user.name and user.email, or export GIT_AUTHOR_NAME and GIT_AUTHOR_EMAIL"
  fi

  # Asked here rather than discovered on the droplet. The ruleset on the target
  # repository refuses a force-push into this namespace, so a label whose branch
  # is already there produces a run that cannot deliver what it wrote -- and it
  # would find that out on a machine that then deletes itself with the only log.
  if git ls-remote --exit-code --heads "$DISPATCH_TARGET_REPO" \
    "barbarosa/work/$label" >/dev/null 2>&1; then
    dispatch_die "'barbarosa/work/$label' is already on $DISPATCH_TARGET_REPO, and the ruleset there refuses to overwrite it. Pick another --label"
  fi

  if [[ -n ${BARBAROSA_PUSH_TOKEN:-} && $DISPATCH_MAX_CLOUD_SECONDS -ge $((DISPATCH_CREDENTIAL_LIFE - DISPATCH_COLLECTION_RESERVE)) ]]; then
    dispatch_die "--max-cloud-seconds must leave ${DISPATCH_COLLECTION_RESERVE}s to push evidence before the credential expires. Use less than $((DISPATCH_CREDENTIAL_LIFE - DISPATCH_COLLECTION_RESERVE))s"
  fi

  # Checked before either crosses. They travel as one line each and are read
  # back in order, so a value carrying a newline hands the far side one secret
  # truncated and another holding the tail of the first.
  local secret fault
  for secret in CLAUDE_CODE_OAUTH_TOKEN DIGITALOCEAN_ACCESS_TOKEN BARBAROSA_PUSH_TOKEN; do
    [[ -n ${!secret:-} ]] || continue
    fault="$(secret_line_fault "$secret" "${!secret}")" || dispatch_die "$fault"
  done

  # Said rather than refused. The run happens either way and its account row
  # reaches the orchestrator's disk; what an absent credential costs is the
  # evidence surviving the droplet, and that is the whole exercise.
  [[ -n ${BARBAROSA_PUSH_TOKEN:-} ]] ||
    echo ">>> No BARBAROSA_PUSH_TOKEN: this job's branch and account will die with the droplet" >&2
}

dispatch_main() {
  local label="" task_file="" model="" permission_mode="" max_budget_usd=""
  local max_cloud_seconds=""
  local mode="dispatch"
  DISPATCH_TARGET_REPO="${BARBAROSA_TARGET_REPO:-}"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --label) label="${2:-}"; shift 2 ;;
      --task-file) task_file="${2:-}"; shift 2 ;;
      --model) model="${2:-}"; shift 2 ;;
      --permission-mode) permission_mode="${2:-}"; shift 2 ;;
      --max-budget-usd) max_budget_usd="${2:-}"; shift 2 ;;
      --max-cloud-seconds) max_cloud_seconds="${2:-}"; shift 2 ;;
      --target-repo) DISPATCH_TARGET_REPO="${2:-}"; shift 2 ;;
      --collect) mode="collect"; shift ;;
      -h | --help) dispatch_usage; exit 0 ;;
      *) dispatch_usage >&2; dispatch_die "unknown argument: $1" ;;
    esac
  done

  command -v doctl >/dev/null ||
    dispatch_die "doctl is not on PATH; it is how the orchestrator is created and found"

  PROJECT_ROOT="$(git rev-parse --show-toplevel)" ||
    dispatch_die "not inside a git repository, and the repository is what a job runs against"

  if [[ $mode == collect ]]; then
    [[ -n $DISPATCH_TARGET_REPO ]] ||
      dispatch_die "--collect needs --target-repo or BARBAROSA_TARGET_REPO; it reads what an orchestrator pushed"
    dispatch_collect
    return 0
  fi

  [[ -n $label ]] || { dispatch_usage >&2; dispatch_die "--label is required"; }
  [[ -n $task_file ]] || { dispatch_usage >&2; dispatch_die "--task-file is required"; }
  [[ -n $model ]] || { dispatch_usage >&2; dispatch_die "--model is required"; }
  [[ -n $permission_mode ]] || { dispatch_usage >&2; dispatch_die "--permission-mode is required"; }
  [[ -n $max_budget_usd ]] || { dispatch_usage >&2; dispatch_die "--max-budget-usd is required"; }
  [[ -n $max_cloud_seconds ]] || { dispatch_usage >&2; dispatch_die "--max-cloud-seconds is required"; }
  [[ $max_cloud_seconds =~ ^[1-9][0-9]*$ ]] ||
    dispatch_die "--max-cloud-seconds must be a positive number of seconds, got: $max_cloud_seconds"
  [[ $max_cloud_seconds -gt $DISPATCH_COLLECTION_RESERVE ]] ||
    dispatch_die "--max-cloud-seconds must be greater than the ${DISPATCH_COLLECTION_RESERVE}s evidence reserve"
  [[ -n $DISPATCH_TARGET_REPO ]] ||
    dispatch_die "--target-repo or BARBAROSA_TARGET_REPO is required; the droplet is deleted when the job ends, so a result that is only on it is one that was thrown away"

  [[ -n ${CLAUDE_CODE_OAUTH_TOKEN:-} ]] ||
    dispatch_die "CLAUDE_CODE_OAUTH_TOKEN is unset; run \`claude setup-token\` on this laptop"
  [[ -n ${DIGITALOCEAN_ACCESS_TOKEN:-} ]] ||
    dispatch_die "DIGITALOCEAN_ACCESS_TOKEN is unset. The orchestrator needs the token itself, not a wrapper that supplies it: it creates the worker and it deletes itself"

  # One droplet per label, so two dispatches do not create two machines under
  # one name and leave whichever the listing does not return billing unwatched.
  # The same transformation spike-sandbox applies, so a label names the same
  # machine everywhere.
  DISPATCH_NAME="$DISPATCH_TAG-$(printf '%s' "$label" | tr '[:upper:]_.' '[:lower:]--')"
  DISPATCH_KEY_DIR="$DISPATCH_STATE_ROOT/$DISPATCH_NAME"
  DISPATCH_REMOTE_DIR="/home/$DISPATCH_USER/$(basename "$PROJECT_ROOT")-$label"
  DISPATCH_STARTED_MARKER="$DISPATCH_REMOTE_DIR.started"
  DISPATCH_LOG="$DISPATCH_REMOTE_DIR.log"
  DISPATCH_RUNNER="$DISPATCH_REMOTE_DIR.runner.sh"
  DISPATCH_MAX_CLOUD_SECONDS="$max_cloud_seconds"
  DISPATCH_CLOUD_DEADLINE_EPOCH="$(($(date +%s) + max_cloud_seconds))"

  dispatch_preflight "$label" "$task_file"

  dispatch_create_orchestrator
  dispatch_start_cloud_watchdog "$label"
  dispatch_give_worker_key
  dispatch_seed_project
  dispatch_build_orchestrator
  dispatch_start_orchestrator "$label" "$TASK_FILE_REL" "$model" \
    "$permission_mode" "$max_budget_usd" "$DISPATCH_CLOUD_DEADLINE_EPOCH"
  dispatch_await_start
  dispatch_report_stale_keys

  echo ">>> '$label' is running on orchestrator $DISPATCH_DROPLET_ID. The laptop is done."
  echo ">>> That droplet makes a worker, waits for the job, pushes the result, and deletes itself."
  echo ">>> Read the result later with: spike-dispatch --collect"
}
