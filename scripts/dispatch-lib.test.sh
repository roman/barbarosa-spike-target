#!/usr/bin/env bash
#
# Covers what the dispatcher refuses, and what it hands the orchestrator.
#
# The refusals carry the weight. This command gives three credentials to a
# machine and then stops watching, so every way it can give them to the wrong
# machine, or report success over a job that never started, has to be closed
# here rather than found afterwards in an account that is missing.
#
# The harness does not suppress errexit around a case. `out="$(run_dispatch …)"
# || true` reads as harmless and is not: bash disables errexit for the whole
# command including the substitution, and it does not come back inside the
# subshell's own `set -e`. A suite written that way validates a shell the
# shipped script is not run under -- writeShellApplication runs it with errexit
# -- and it hid a real defect once already, where a pipeline aborted the process
# before the line that reports why.
#
# doctl and ssh are stubbed after the library is sourced, so the real
# definitions are what get replaced.
# shellcheck disable=SC2329,SC2034

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

pass_count=0
fail_count=0
declare -a failures=()

_pass() {
  printf 'PASS: %s\n' "$1"
  pass_count=$((pass_count + 1))
}

_fail() {
  printf 'FAIL: %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3" >&2
  fail_count=$((fail_count + 1))
  failures+=("$1")
}

assert_eq() {
  local name="$1" expected="$2" got="$3"
  if [[ "$expected" == "$got" ]]; then _pass "$name"; else _fail "$name" "$expected" "$got"; fi
}

assert_contains() {
  local name="$1" needle="$2" haystack="$3"
  if [[ "$haystack" == *"$needle"* ]]; then _pass "$name"; else _fail "$name" "*$needle*" "$haystack"; fi
}

assert_excludes() {
  local name="$1" needle="$2" haystack="$3"
  if [[ "$haystack" != *"$needle"* ]]; then _pass "$name"; else _fail "$name" "no $needle" "$haystack"; fi
}

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# A committed repository to dispatch from, so the preflight has something real
# to read. The suite must never dispatch from the checkout it lives in: that one
# has uncommitted work in it while this is being written.
FIXTURE_REPO="$WORK_DIR/project"
mkdir -p "$FIXTURE_REPO/docs"
git init -q -b master "$FIXTURE_REPO"
git -C "$FIXTURE_REPO" config user.name tester
git -C "$FIXTURE_REPO" config user.email tester@example.com
printf 'do the thing\n' >"$FIXTURE_REPO/docs/task.md"
git -C "$FIXTURE_REPO" add docs/task.md
git -C "$FIXTURE_REPO" -c commit.gpgsign=false commit -qm seed

# A bare repository standing in for the target, so ls-remote in the preflight
# answers without reaching GitHub.
TARGET="$WORK_DIR/target.git"
git init -q --bare "$TARGET"

# Runs dispatch_main in a subshell against stubs for everything that would reach
# DigitalOcean or open a connection.
run_dispatch() {
  (
    set -euo pipefail
    # Defaulted with `-` rather than `:-`, so a case that sets one of these to
    # the empty string is asking for it to be absent and gets that rather than
    # the default back.
    export CLAUDE_CODE_OAUTH_TOKEN="${CLAUDE_CODE_OAUTH_TOKEN-sk-ant-oat-0000000000000000000000000000000000000000}"
    export DIGITALOCEAN_ACCESS_TOKEN="${DIGITALOCEAN_ACCESS_TOKEN-dop_v1_MUSTNOTREACHARGV}"
    export BARBAROSA_ORCHESTRATOR_IMAGE="${BARBAROSA_ORCHESTRATOR_IMAGE-241333869}"
    export BARBAROSA_ORCHESTRATOR_SSH_KEYS="${BARBAROSA_ORCHESTRATOR_SSH_KEYS-07:0a}"
    export BARBAROSA_TARGET_REPO="${BARBAROSA_TARGET_REPO-$TARGET}"
    export BARBAROSA_ORCHESTRATOR_START_TIMEOUT="${BARBAROSA_ORCHESTRATOR_START_TIMEOUT-0}"
    export XDG_STATE_HOME="${STUB_STATE_HOME-$WORK_DIR/state}"
    # shellcheck source=./secret-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/secret-lib.sh"
    # shellcheck source=./droplet-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/droplet-lib.sh"
    # shellcheck source=./dispatch-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/dispatch-lib.sh"
    cd "${STUB_CWD:-$FIXTURE_REPO}"

    # A function rather than a script on PATH, because `command -v` finds a
    # function too and that is what dispatch_main asks.
    stub_created="$WORK_DIR/created.$BASHPID"
    rm -f "$stub_created"
    [[ -z ${STUB_DROPLET_EXISTS:-} ]] || : >"$stub_created"
    doctl() {
      printf '%s\n' "$*" >>"${STUB_DOCTL_LOG:-/dev/null}"
      case "$*" in
        *"ssh-key import"*) printf '%s\n' "${STUB_SSH_KEY_ID:-98765}" ;;
        *"ssh-key list"*) printf '%s\n' "${STUB_SSH_KEY_NAMES-}" ;;
        *"droplet create"*)
          : >"$stub_created"
          return "${STUB_CREATE_RC:-0}"
          ;;
        *"droplet list"*)
          [[ -e $stub_created ]] || return 0
          # Answered by the columns asked for. The sweep asks for Name alone,
          # and a stub that always printed three columns would match no
          # directory and forget every host key.
          case "$*" in
            *"--format Name "*)
              [[ -z ${STUB_LIST_RC:-} ]] || return "$STUB_LIST_RC"
              printf '%s\n' "${STUB_RUNNING_NAME-$DISPATCH_NAME}"
              ;;
            *) printf '%s    %s    %s\n' "${STUB_DROPLET_ID:-55555}" "$DISPATCH_NAME" \
              "${STUB_DROPLET_ADDRESS-198.51.100.20}" ;;
          esac
          ;;
      esac
    }

    # The readiness probe reaches the droplet through ssh directly, so ssh
    # itself is shadowed: without this a case would open a connection to an
    # address nobody owns. Its arguments say whether the machine answering gets
    # verified, so they are recorded rather than discarded.
    ssh() {
      printf '%s\n' "$*" >>"${STUB_SSH_LOG:-/dev/null}"
      return "${STUB_PROBE_RC:-0}"
    }

    # Every call the dispatcher makes to the orchestrator, with its stdin. The
    # three secrets travel that way, so recording it is what lets a case assert
    # where they went.
    dispatch_ssh() {
      local body
      body="$(cat)" || body=""
      {
        printf 'CMD %s\n' "$*"
        [[ -z $body ]] || printf 'STDIN %s\n' "$body"
      } >>"${STUB_DISPATCH_SSH_LOG:-/dev/null}"
      # Told apart by content rather than by call order, which survives the
      # dispatcher being reordered. `test -f` appears only in the wait for the
      # marker -- matching on the marker's own name would also match the launch,
      # which names it as an argument.
      case "$*" in
        *"test -f"*) return "${STUB_STARTED_RC:-0}" ;;
        # The build happens while the dispatch is still watching, so its store
        # path comes back over this connection.
        *"nix build"*)
          [[ -z ${STUB_BUILD_RC:-} ]] || return "$STUB_BUILD_RC"
          printf '%s\n' "${STUB_ORCHESTRATOR_BIN-/nix/store/stub-spike-orchestrate}"
          ;;
      esac
      return 0
    }

    dispatch_seed_project() { return "${STUB_SEED_RC:-0}"; }

    dispatch_main "$@"
  )
}

# Captured without putting the case in a context that disables errexit. See the
# note at the top: `|| true` around the substitution would switch it off inside
# the subshell too.
dispatch_output() {
  local out rc=0
  set +e
  out="$(run_dispatch "$@" 2>&1)"
  rc=$?
  set -e
  printf '%s' "$out"
  return "$rc"
}

JOB=(--label s1-01 --task-file docs/task.md --model sonnet
  --permission-mode bypassPermissions --max-budget-usd 1)

# --- The harness measures the shipped shell ----------------------------------

# Asserted rather than assumed, because a harness that quietly disables errexit
# passes every other case in this file against a shell nobody runs.
errexit_probe() {
  (
    set -euo pipefail
    false
    echo REACHED
  )
}
probe_out=""
set +e
probe_out="$(errexit_probe 2>&1)"
set -e
assert_eq "a case runs with errexit live, as the shipped script does" "" "$probe_out"

# --- Refusals before anything is created -------------------------------------

out="$(BARBAROSA_TARGET_REPO='' dispatch_output "${JOB[@]}")" || true
assert_contains "a dispatch with nowhere to push is refused" \
  "BARBAROSA_TARGET_REPO is required" "$out"
assert_contains "and the reason is that the droplet is deleted" "thrown away" "$out"

out="$(CLAUDE_CODE_OAUTH_TOKEN='' dispatch_output "${JOB[@]}")" || true
assert_contains "a dispatch with no subscription token is refused" \
  "CLAUDE_CODE_OAUTH_TOKEN is unset" "$out"

# The orchestrator needs the token itself. The operator's doctl is a wrapper
# that supplies one, and a wrapper cannot travel to a droplet.
out="$(DIGITALOCEAN_ACCESS_TOKEN='' dispatch_output "${JOB[@]}")" || true
assert_contains "a dispatch with no DigitalOcean token is refused" \
  "DIGITALOCEAN_ACCESS_TOKEN is unset" "$out"
assert_contains "and the reason is that a wrapper cannot travel" \
  "not a wrapper that supplies it" "$out"

out="$(dispatch_output --label 'not a branch name' --task-file docs/task.md \
  --model sonnet --permission-mode bypassPermissions --max-budget-usd 1)" || true
assert_contains "a label that cannot be a branch is refused" "--label must match" "$out"

out="$(dispatch_output --label s1-01 --task-file docs/absent.md --model sonnet \
  --permission-mode bypassPermissions --max-budget-usd 1)" || true
assert_contains "a task file that is not there is refused" "task file not found" "$out"

# The orchestrator sees the pushed tree and the worker sees what the
# orchestrator pushes on. An uncommitted change is invisible at both removes.
printf 'uncommitted\n' >"$FIXTURE_REPO/docs/task.md"
out="$(dispatch_output "${JOB[@]}")" || true
assert_contains "a dirty worktree is refused" "uncommitted changes" "$out"
git -C "$FIXTURE_REPO" checkout -q -- docs/task.md

# A secret carrying a newline shifts every secret written after it, so the
# orchestrator starts with one truncated and another holding the tail of the
# first -- and then answers 401 to everything, minutes later, on a machine
# nobody is watching.
out="$(DIGITALOCEAN_ACCESS_TOKEN=$'dop_v1\nrest' dispatch_output "${JOB[@]}")" || true
assert_contains "a secret spanning two lines is refused before it crosses" \
  "spans multiple lines" "$out"

out="$(CLAUDE_CODE_OAUTH_TOKEN=$'sk-ant-oat-x\r' dispatch_output "${JOB[@]}")" || true
assert_contains "and so is one carrying a carriage return" "carriage return" "$out"

# The ruleset on the target repository refuses a force-push into this namespace,
# so a label already there produces a run that cannot deliver what it wrote --
# and it would find that out on a droplet that then deletes itself.
git -C "$FIXTURE_REPO" push -q "$TARGET" "HEAD:refs/heads/barbarosa/work/taken"
out="$(dispatch_output --label taken --task-file docs/task.md --model sonnet \
  --permission-mode bypassPermissions --max-budget-usd 1)" || true
assert_contains "a label already on the target repository is refused here" \
  "already on" "$out"
assert_contains "and the reason is the ruleset rather than a preference" \
  "refuses to overwrite" "$out"

# The evidence is pushed after the run, with a credential that dies after an
# hour. spike-sandbox's own default wait is two hours, so a run allowed to reach
# it has the droplet holding its branch, its ledger and its log deleted anyway --
# and then reads as a run that was never dispatched.
out="$(SANDBOX_RUN_TIMEOUT=7200 BARBAROSA_PUSH_TOKEN=ghs_x dispatch_output "${JOB[@]}")" || true
assert_contains "a run allowed to outlast its push credential is refused" \
  "the push credential dies after" "$out"
assert_contains "and the operator is told what to do about it" \
  "Lower it" "$out"

# Without a credential there is nothing to outlast, and the operator has already
# been told the results will die with the droplet.
out="$(SANDBOX_RUN_TIMEOUT=7200 dispatch_output "${JOB[@]}")" || true
assert_excludes "a dispatch with no credential is not refused for the timeout" \
  "the push credential dies after" "$out"

out="$(SANDBOX_RUN_TIMEOUT=notanumber BARBAROSA_PUSH_TOKEN=ghs_x dispatch_output "${JOB[@]}")" || true
assert_contains "and a timeout that is not a number is refused before it is compared" \
  "must be a number of seconds" "$out"

# --- A droplet left under this label -----------------------------------------

# DigitalOcean allows duplicate names, so creating beside it would leave this
# driving whichever the listing returned first and the other billing unnoticed.
out="$(STUB_DROPLET_EXISTS=yes dispatch_output "${JOB[@]}")" || true
assert_contains "a droplet already running under this label stops the dispatch" \
  "is already running" "$out"
assert_contains "and the operator is given the command that destroys it" \
  "droplet delete 55555 --force" "$out"
assert_excludes "and no secret is sent to it" "sk-ant-oat" "$out"

# --- Creating one, and what it is told ---------------------------------------

doctl_log="$WORK_DIR/doctl.log"
ssh_log="$WORK_DIR/dispatch-ssh.log"
: >"$doctl_log"
: >"$ssh_log"
out="$(STUB_DOCTL_LOG="$doctl_log" STUB_DISPATCH_SSH_LOG="$ssh_log" \
  BARBAROSA_PUSH_TOKEN=ghs_MUSTREACHTHEDROPLET \
  dispatch_output "${JOB[@]}")" || true
calls="$(cat "$doctl_log")"
sent="$(cat "$ssh_log")"

assert_contains "an orchestrator is created for the job" \
  "droplet create barbarosa-orchestrator-s1-01" "$calls"
assert_contains "and it is tagged so it can always be found" \
  "--tag-name barbarosa-orchestrator" "$calls"

# The orchestrator cannot use the operator's key: that key's private half is on
# the laptop, which is the machine this exists to stop needing.
assert_contains "a key is registered for the orchestrator to reach its worker" \
  "ssh-key import barbarosa-orchestrator-s1-01-worker" "$calls"
assert_contains "the orchestrator is told to make its worker with that key" \
  "SANDBOX_DROPLET_SSH_KEYS=98765" "$sent"
assert_contains "and to take it off the account on its way out" \
  "ORCHESTRATE_SSH_KEY_ID=98765" "$sent"

# Built while this dispatch is still watching. Detaching the build instead puts
# minutes of evaluation on the far side of the last connection that can report
# anything, and a failure there is a droplet up, no job, and a timeout that says
# only that the job never started.
assert_contains "the orchestrator is built before it is started" "nix build" "$sent"

# Sent rather than left to default: the droplet has no environment of its own
# for the operator to have set this in, and spike-sandbox's default is twice the
# credential's life.
assert_contains "the run's timeout crosses with the job" \
  "SANDBOX_RUN_TIMEOUT=3000" "$sent"
assert_contains "and the job runs the store path that build produced" \
  "/nix/store/stub-spike-orchestrate/bin/spike-orchestrate" "$sent"

# A script rather than a command string, for the reason sandbox_launch_spike
# gives: quoting a multi-line script through ssh, setsid and bash -c in one
# expression is a defect waiting to happen.
assert_contains "the job is detached from the connection that starts it" \
  "setsid bash /home/worker/project-s1-01.runner.sh" "$sent"
assert_contains "and its stdin is closed rather than left to the shell" \
  "</dev/null" "$sent"
assert_contains "and it records how the orchestrator ended" \
  "spike-orchestrate exited" "$sent"
assert_contains "and it is told where to push the result" \
  "--target-repo $TARGET" "$sent"

# All three cross on stdin, one per line, and none reaches a command line.
assert_contains "the subscription token crosses on stdin" "STDIN sk-ant-oat" "$sent"

# Read by the shell on the far side and exported, not read by the detached
# process. A background job in a non-interactive shell gets its stdin from
# /dev/null, so a detached reader sees EOF -- which is what happened.
assert_contains "the far side reads them and exports them" \
  "export CLAUDE_CODE_OAUTH_TOKEN DIGITALOCEAN_ACCESS_TOKEN BARBAROSA_PUSH_TOKEN" "$sent"
assert_contains "and so does the DigitalOcean token" "dop_v1_MUSTNOTREACHARGV" "$sent"
assert_contains "and so does the push credential" "ghs_MUSTREACHTHEDROPLET" "$sent"
assert_excludes "no secret reaches a doctl argument" "sk-ant-oat" "$calls"
assert_excludes "nor the DigitalOcean token" "dop_v1_MUSTNOTREACHARGV" "$calls"
assert_excludes "nor the push credential" "ghs_MUSTREACHTHEDROPLET" "$calls"

# The three arrive in the order the orchestrator reads them back.
assert_contains "they arrive in the order they are read" \
  $'STDIN sk-ant-oat-0000000000000000000000000000000000000000\ndop_v1_MUSTNOTREACHARGV\nghs_MUSTREACHTHEDROPLET' "$sent"

assert_contains "and the laptop is told it is finished" "The laptop is done" "$out"

# --- The way back to a droplet that is still running -------------------------

STATE_DIR="$WORK_DIR/state/barbarosa/dispatch/barbarosa-orchestrator-s1-01"

# The host key outlives the dispatch on purpose. A dispatch that died holding
# the only copy leaves a droplet that is running, findable by tag, reachable
# with the operator's own key, and impossible to verify -- so the only safe
# recourse left is to destroy it without looking at it.
assert_eq "the orchestrator's host key survives the dispatch" \
  "yes" "$([[ -s $STATE_DIR/host_key && -s $STATE_DIR/known_hosts ]] && echo yes)"
assert_contains "and the operator is given the command that uses it" \
  "UserKnownHostsFile=$STATE_DIR/known_hosts" "$out"
assert_contains "which verifies rather than trusts" "StrictHostKeyChecking=yes" "$out"

# Two private keys: one that says which machine is the orchestrator, and one
# that opens every worker it makes.
assert_eq "and neither key is readable by anyone else" \
  "700" "$(stat -c %a "$STATE_DIR")"
assert_eq "nor is the directory above them" \
  "700" "$(stat -c %a "$WORK_DIR/state/barbarosa/dispatch")"

# --- Forgetting a droplet that is gone ---------------------------------------

# The host key of a droplet that no longer exists identifies nothing, and
# collecting is the first moment anything asks DigitalOcean whether it is still
# there.
mkdir -p "$WORK_DIR/state/barbarosa/dispatch/barbarosa-orchestrator-departed"
out="$(STUB_DROPLET_EXISTS=yes STUB_RUNNING_NAME=barbarosa-orchestrator-s1-01 \
  dispatch_output --collect)" || true
assert_eq "the key of a droplet that is gone is forgotten" \
  "" "$([[ -d $WORK_DIR/state/barbarosa/dispatch/barbarosa-orchestrator-departed ]] && echo yes)"
assert_eq "and the key of one still running is kept" \
  "yes" "$([[ -d $STATE_DIR ]] && echo yes)"
assert_contains "and the sweep says what it did" "no longer exist" "$out"

# A sweep that cannot ask must not guess. Deleting on a failed listing throws
# away the only way back to a machine that is still billing.
mkdir -p "$WORK_DIR/state/barbarosa/dispatch/barbarosa-orchestrator-unknown"
out="$(STUB_DROPLET_EXISTS=yes STUB_LIST_RC=1 dispatch_output --collect)" || true
assert_eq "a listing that did not happen forgets nothing" \
  "yes" "$([[ -d $WORK_DIR/state/barbarosa/dispatch/barbarosa-orchestrator-unknown ]] && echo yes)"
assert_contains "and says no host key was removed" "no host key was removed" "$out"

# --- A job that never started ------------------------------------------------

# Without this the dispatch reports success on the strength of setsid having
# forked. `nix run` evaluates the flake first, and an evaluation error leaves a
# droplet up, no job running, and a laptop being told it can close the lid.
: >"$ssh_log"
out="$(STUB_STARTED_RC=1 STUB_DISPATCH_SSH_LOG="$ssh_log" dispatch_output "${JOB[@]}")" || true
assert_contains "a job that never started is not reported as running" \
  "did not start the job" "$out"
assert_excludes "and the laptop is not told it is finished" "The laptop is done" "$out"
assert_contains "the operator is given the droplet still billing" \
  "droplet delete 55555 --force" "$out"
assert_contains "and shown the log that says why" "tail -20" "$(cat "$ssh_log")"

# --- Collecting --------------------------------------------------------------

out="$(BARBAROSA_TARGET_REPO='' dispatch_output --collect)" || true
assert_contains "collecting with nowhere to read from is refused" \
  "--collect needs --target-repo" "$out"

: >"$doctl_log"
out="$(STUB_DOCTL_LOG="$doctl_log" dispatch_output --collect)" || true
assert_contains "what has been pushed comes back under refs/barbarosa" \
  "barbarosa/work/taken" "$out"
# The question an operator coming back to a laptop actually has.
assert_contains "and collecting asks what is still running" \
  "droplet list --tag-name barbarosa-worker" "$(cat "$doctl_log")"
assert_excludes "while creating nothing" "droplet create" "$(cat "$doctl_log")"

printf '\n%d passed, %d failed\n' "$pass_count" "$fail_count"
if [[ $fail_count -gt 0 ]]; then
  printf 'failed: %s\n' "${failures[@]}" >&2
  exit 1
fi
