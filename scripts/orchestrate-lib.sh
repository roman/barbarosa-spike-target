#!/usr/bin/env bash
# shellcheck shell=bash
#
# Runs one job on a worker, gets the result somewhere durable, and deletes the
# machine it is running on.
#
# It exists so that a run does not need the laptop. spike-sandbox already
# creates a worker, runs a job on it and destroys it, but something has to stay
# awake for the length of that, and until now the something was the laptop. This
# runs on a droplet instead, and the laptop's part ends when this starts.
#
# One job per orchestrator. A droplet that took a second job would need a queue,
# and a queue is what docs/developer/job-model-decisions.md rejected: it brings
# ordering, starvation, and a promise about when a job will run that this cannot
# keep. When more than one job at a time is wanted, the answer there is
# admission control against a pool of workers, and the machine worth keeping
# warm is the worker with its object store rather than this one.
#
# The result does not stay here. This droplet is deleted at the end of the job,
# so a branch or an account row that is only on it is one that was thrown away.
# Both are pushed to the target repository before anything is destroyed.
#
# Three secrets arrive in the environment, put there by the shell that starts
# this. See orchestrate_check_secrets for why that channel and not stdin.
#   CLAUDE_CODE_OAUTH_TOKEN    runs the session
#   DIGITALOCEAN_ACCESS_TOKEN  makes the worker, and deletes this machine
#   BARBAROSA_PUSH_TOKEN       pushes the result. It expires in an hour, which
#                              is why it belongs to the job rather than to a
#                              machine that might have waited.

# The metadata service, which is how a droplet learns which droplet it is.
# /run/do-metadata/v1.json holds the same answer and is readable by root alone,
# correctly: it also carries the user-data, which is where this machine's ssh
# host key arrived.
ORCHESTRATE_METADATA_URL="${ORCHESTRATE_METADATA_URL:-http://169.254.169.254/metadata/v1/id}"
ORCHESTRATE_API="${ORCHESTRATE_API:-https://api.digitalocean.com/v2}"

# Carried by the droplet this runs on, and named in the message a machine that
# cannot delete itself leaves behind -- which is the one moment the tag is worth
# anything, because it is how the operator finds a droplet that is still
# billing. Set here rather than in orchestrate_main so that message cannot fail
# for want of a variable.
ORCHESTRATE_TAG="${ORCHESTRATE_TAG:-barbarosa-orchestrator}"
ORCHESTRATE_COLLECTION_RESERVE="${ORCHESTRATE_COLLECTION_RESERVE:-120}"

orchestrate_usage() {
  cat <<'EOF'
Usage: spike-orchestrate --repo DIR --label L --task-file F --model M
                         --permission-mode P --max-budget-usd N
                         --cloud-deadline-epoch N
                         --target-repo URL --started-marker FILE

Runs one job on a worker it creates, pushes what the job produced to the target
repository, and then deletes the droplet this is running on.

Every argument is required. The three secrets arrive in the environment:
CLAUDE_CODE_OAUTH_TOKEN, DIGITALOCEAN_ACCESS_TOKEN and BARBAROSA_PUSH_TOKEN.

This is started by spike-dispatch and is not meant to be run by hand.
EOF
}

orchestrate_log() {
  printf '%s spike-orchestrate: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1"
}

orchestrate_die() {
  orchestrate_log "$1" >&2
  exit 2
}

# This droplet's own id, asked of the metadata service rather than remembered
# from anywhere. A machine that deleted by an id it was told could delete
# another machine if it was told wrongly, and every droplet on the account is
# within reach of the token this holds.
orchestrate_own_id() {
  local id
  id="$(curl -sf --max-time 10 --retry 3 --retry-all-errors --retry-delay 2 \
    "$ORCHESTRATE_METADATA_URL")" || return 1
  [[ $id =~ ^[0-9]+$ ]] || return 1
  printf '%s' "$id"
}

# Every call to DigitalOcean from here. The token goes in a config file on stdin
# rather than in a -H argument, because an argument is readable in
# /proc/<pid>/cmdline by anything else on the machine -- and this token creates
# and bills droplets without limit. That exposure is the one spike-audit exists
# to catch on a worker, and it is no more acceptable here.
#
# Prints the HTTP status and nothing else.
# Retried, because the consequence of one dropped connection here is a droplet
# that bills until a person notices. A failed call prints 000 and the caller
# treats it as a refusal, and the complaint it writes goes to a log on the
# machine it just failed to delete.
orchestrate_api() {
  local method="$1" path="$2"
  printf 'header = "Authorization: Bearer %s"\n' "$DIGITALOCEAN_ACCESS_TOKEN" |
    curl -s -o /dev/null -w '%{http_code}' --max-time 30 \
      --retry 3 --retry-all-errors --retry-delay 2 \
      -K - -X "$method" "$ORCHESTRATE_API/$path"
}

# The key the dispatcher registered so this machine could reach its worker. It
# opens every worker this orchestrator made and it is registered against the
# whole account, so it goes before the machine does rather than being left
# behind by a droplet that no longer exists to clean it up.
orchestrate_delete_worker_key() {
  [[ -n ${ORCHESTRATE_SSH_KEY_ID:-} ]] || return 0
  local code
  code="$(orchestrate_api DELETE "account/keys/$ORCHESTRATE_SSH_KEY_ID")"
  [[ $code == 204 ]] ||
    orchestrate_log "DigitalOcean answered $code when asked to delete ssh key $ORCHESTRATE_SSH_KEY_ID; it is still on the account" >&2
}

# Armed once the secrets are in hand, and every exit after that goes through it.
#
# spike-sandbox protects its worker with a trap and this protected nothing, so
# any exit after the marker was written -- a signal, the out-of-memory killer on
# a machine with one core and two gigabytes, an unguarded failure -- left this
# droplet and its worker running, with the dispatch already gone and the laptop
# already told it was finished.
#
# Guarded against running twice, because retiring ends in orchestrate_die and
# that would re-enter the handler.
ORCHESTRATE_RETIRING=""

orchestrate_on_exit() {
  [[ -z $ORCHESTRATE_RETIRING ]] || return 0
  ORCHESTRATE_RETIRING="yes"
  orchestrate_retire
}

orchestrate_remaining_seconds() {
  local remaining
  remaining="$((CLOUD_DEADLINE_EPOCH - $(date +%s)))"
  [[ $remaining -gt 0 ]] || return 1
  printf '%s' "$remaining"
}

# Deleting the machine this is running on. The API answers 204 and the process
# then goes away with the droplet, so nothing after this is guaranteed to run.
orchestrate_retire() {
  local id code
  id="$(orchestrate_own_id)" ||
    orchestrate_die "cannot ask the metadata service which droplet this is, so this machine will not delete itself. It is running and billing, and it is tagged $ORCHESTRATE_TAG"

  orchestrate_delete_worker_key

  orchestrate_log "deleting droplet $id"
  code="$(orchestrate_api DELETE "droplets/$id")"
  [[ $code == 204 ]] ||
    orchestrate_die "DigitalOcean answered $code when asked to delete droplet $id, which is running and billing"

  # Waiting rather than returning. DigitalOcean has accepted the delete and the
  # machine has seconds to live; returning would let the caller start something
  # on it.
  sleep 120
  orchestrate_die "droplet $id was told to delete itself two minutes ago and is still here"
}

# The run. spike-sandbox creates the worker, seeds it from the clone here, waits
# out the detached session, pulls back the branch and the capture, writes the
# account row and destroys the worker.
orchestrate_run_job() {
  local run_rc=0 remaining worker_seconds

  # spike-sandbox takes the repository from `git rev-parse --show-toplevel`
  # rather than from an argument, so it has to be run from inside one. The
  # runner that starts this is detached from a shell sitting in the account's
  # home, which is not a repository at all.
  cd "$REPO_DIR" ||
    orchestrate_die "$REPO_DIR is not there, and it is the repository the job runs against"

  remaining="$(orchestrate_remaining_seconds)" ||
    orchestrate_die "CloudCostCeilingReached: the cloud deadline passed before the worker started"
  worker_seconds="$((remaining - ORCHESTRATE_COLLECTION_RESERVE))"
  [[ $worker_seconds -gt 0 ]] ||
    orchestrate_die "CloudCostCeilingReached: less than ${ORCHESTRATE_COLLECTION_RESERVE}s remains to run and collect evidence"

  orchestrate_log "running $LABEL"
  BARBAROSA_PUSH_TOKEN="$PUSH_TOKEN" \
    SANDBOX_PROVIDER=digitalocean \
    SANDBOX_CLOUD_DEADLINE_DETAIL="CloudCostCeilingReached: the run reached its cloud deadline" \
    timeout --signal=TERM --kill-after=30 "$worker_seconds" spike-sandbox \
    --label "$LABEL" \
    --task-file "$REPO_DIR/$TASK_FILE" \
    --model "$MODEL" \
    --permission-mode "$PERMISSION_MODE" \
    --max-budget-usd "$MAX_BUDGET_USD" \
    --out-dir "$OUT_DIR" || run_rc=$?

  orchestrate_log "$LABEL finished with exit code $run_rc"
  return "$run_rc"
}

# The branch and the account, onto the target repository.
#
# Two pushes rather than one, because they answer different questions and one
# can succeed without the other. The branch is what the session wrote. The
# account is what the harness saw, and it exists even for a run that wrote
# nothing -- which is the case release one was designed around.
#
# Both land under barbarosa/, which is the namespace the target repository's
# ruleset covers: append-only inside it, closed outside it.
orchestrate_push_evidence() {
  local rc=0

  if [[ -z $PUSH_TOKEN ]]; then
    orchestrate_log "no push credential: the branch and the account for $LABEL stay on this droplet and die with it" >&2
    return 1
  fi
  export BARBAROSA_PUSH_TOKEN="$PUSH_TOKEN"

  # spike-sandbox names its branch for the label alone. Renaming it on the way
  # out rather than there keeps a Lima run on a laptop free of a convention only
  # GitHub cares about.
  if git -C "$REPO_DIR" rev-parse --verify --quiet "refs/heads/spike/$LABEL" >/dev/null; then
    git -C "$REPO_DIR" push -q "$TARGET_REPO" \
      "refs/heads/spike/$LABEL:refs/heads/barbarosa/work/$LABEL" || rc=$?
    [[ $rc -ne 0 ]] || orchestrate_log "pushed barbarosa/work/$LABEL"
    [[ $rc -eq 0 ]] || orchestrate_log "could not push the branch for $LABEL" >&2
  else
    orchestrate_log "$LABEL left no branch to push" >&2
  fi

  orchestrate_push_account || rc=$?
  return "$rc"
}

# Everything the run produced, as a commit of its own, built with plumbing rather
# than by checking anything out. It lands beside the branch rather than on it, so
# a reader asking what happened does not have to trust a session's own commits to
# find out.
#
# The whole capture and not just the account row. spike-run writes the tokens,
# the cost and the window readings into runs/<id>/row.json, beside the
# transcript, the stderr and the ledger; sandbox_pull_capture brings all of it
# here, and this machine is deleted seconds from now. Pushing one file meant
# every run nobody watched reported success while destroying the measurement
# that S1, SPK11 and SPK12 exist to take.
orchestrate_push_account() {
  [[ -f "$OUT_DIR/account.jsonl" ]] || {
    orchestrate_log "no account row for $LABEL, which should not be possible" >&2
    return 1
  }

  # An index of its own, so nothing touches the one the working tree uses -- a
  # job may still be running against it. A path rather than a file: git refuses
  # an index that exists and is empty, which is what mktemp would hand it.
  local index tree commit rc=0
  index="$(mktemp -d)/index"

  # --force because an ignore rule here drops the file it names and says nothing.
  # The capture sits outside the working tree, so the repository's own .gitignore
  # does not reach it -- but .git/info/exclude and a global excludes file both
  # do, and either would silently discard the very files this is rescuing.
  GIT_INDEX_FILE="$index" git --git-dir="$REPO_DIR/.git" --work-tree="$OUT_DIR" \
    add --force --all || rc=1
  [[ $rc -ne 0 ]] ||
    tree="$(GIT_INDEX_FILE="$index" git --git-dir="$REPO_DIR/.git" \
      --work-tree="$OUT_DIR" write-tree)" || rc=1
  rm -f "$index"

  [[ $rc -eq 0 && -n ${tree:-} ]] || {
    orchestrate_log "could not build a commit from the capture in $OUT_DIR" >&2
    return 1
  }

  commit="$(git -C "$REPO_DIR" commit-tree "$tree" \
    -m "Account for $LABEL, from an orchestrator that is not the laptop")" || return 1

  git -C "$REPO_DIR" push -q "$TARGET_REPO" \
    "$commit:refs/heads/barbarosa/account/$LABEL" || {
    orchestrate_log "could not push the account for $LABEL" >&2
    return 1
  }
  orchestrate_log "pushed barbarosa/account/$LABEL"
}

# The three secrets arrive in the environment, put there by the shell the
# dispatcher runs on this machine.
#
# Not on this process's stdin, which was the first attempt and does not work: a
# background job in a non-interactive shell has its stdin redirected from
# /dev/null before any explicit redirection, so a detached reader gets EOF and
# never sees what was piped to the connection. spike-sandbox already delivers
# secrets to a detached job this way for the same reason.
#
# The environment is a channel A6 already examined and accepted: /proc/PID/environ
# is readable by anything running as this user, which on a machine whose whole
# job is one run is the same bargain the subscription token already makes.
orchestrate_check_secrets() {
  [[ -n ${CLAUDE_CODE_OAUTH_TOKEN:-} ]] ||
    orchestrate_die "CLAUDE_CODE_OAUTH_TOKEN is not in the environment, so no session could run"
  [[ -n ${DIGITALOCEAN_ACCESS_TOKEN:-} ]] ||
    orchestrate_die "DIGITALOCEAN_ACCESS_TOKEN is not in the environment, so this machine could neither make a worker nor delete itself"

  # Absent rather than empty is the ordinary case for this one: a dispatch
  # without a push credential says so and runs anyway.
  PUSH_TOKEN="${BARBAROSA_PUSH_TOKEN:-}"
}

orchestrate_main() {
  REPO_DIR=""
  LABEL=""
  TASK_FILE=""
  MODEL=""
  PERMISSION_MODE=""
  MAX_BUDGET_USD=""
  CLOUD_DEADLINE_EPOCH=""
  TARGET_REPO=""
  STARTED_MARKER=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --repo) REPO_DIR="${2:-}"; shift 2 ;;
      --label) LABEL="${2:-}"; shift 2 ;;
      --task-file) TASK_FILE="${2:-}"; shift 2 ;;
      --model) MODEL="${2:-}"; shift 2 ;;
      --permission-mode) PERMISSION_MODE="${2:-}"; shift 2 ;;
      --max-budget-usd) MAX_BUDGET_USD="${2:-}"; shift 2 ;;
      --cloud-deadline-epoch) CLOUD_DEADLINE_EPOCH="${2:-}"; shift 2 ;;
      --target-repo) TARGET_REPO="${2:-}"; shift 2 ;;
      --started-marker) STARTED_MARKER="${2:-}"; shift 2 ;;
      -h | --help) orchestrate_usage; exit 0 ;;
      *) orchestrate_usage >&2; orchestrate_die "unknown argument: $1" ;;
    esac
  done

  local missing
  for missing in REPO_DIR LABEL TASK_FILE MODEL PERMISSION_MODE MAX_BUDGET_USD \
    CLOUD_DEADLINE_EPOCH \
    TARGET_REPO STARTED_MARKER; do
    [[ -n ${!missing} ]] ||
      orchestrate_die "$missing is unset; spike-dispatch sets it, so this is a broken handover rather than a missing argument"
  done
  [[ $CLOUD_DEADLINE_EPOCH =~ ^[1-9][0-9]*$ ]] ||
    orchestrate_die "--cloud-deadline-epoch must be a positive Unix time, got: $CLOUD_DEADLINE_EPOCH"

  orchestrate_check_secrets

  # Armed here rather than earlier: retiring needs the DigitalOcean token, and a
  # handler that ran before the secrets arrived would fail on an unset variable
  # instead of deleting anything. Everything that can leave a droplet running
  # happens after this line.
  trap orchestrate_on_exit EXIT
  trap 'exit 143' TERM
  trap 'exit 130' INT

  OUT_DIR="$REPO_DIR-out"
  mkdir -p "$OUT_DIR"

  # Written after the secrets are read and the arguments checked, and before the
  # run. It is the only thing that tells the dispatcher this reached the point
  # of working rather than dying on a flake evaluation, and the dispatcher waits
  # for it before it says the laptop is finished. Written atomically, so a
  # reader that sees it cannot be seeing half of it.
  : >"$STARTED_MARKER.tmp"
  mv "$STARTED_MARKER.tmp" "$STARTED_MARKER"
  orchestrate_log "started for $LABEL"

  # Not fatal on either side. A run that crashed still has an account row and
  # that row is what release one asks for, and evidence that could not be pushed
  # must not stop the droplet being deleted -- an orchestrator left running is a
  # bill, where a lost result is one run.
  orchestrate_run_job || true
  orchestrate_push_evidence || true

  # Retiring is the exit handler's job, on this path as much as on the ones that
  # do not reach here. Calling it directly as well would be a second way to do
  # the same thing, and the two would drift.
}
