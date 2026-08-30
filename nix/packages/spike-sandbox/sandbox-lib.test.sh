#!/usr/bin/env bash
#
# Covers what the account records at each of the wrapper's exits. The Lima
# collaborators are stubbed after the library is sourced, which reaches every
# transition without a VM: the transitions are where the endings are decided,
# and leaving them to a real run is how three wrong endings shipped once
# already.
#
# The stubs are called by the sourced library rather than from this file, and
# the variables they set are read by its exit handler, which shellcheck cannot
# see from here.
# shellcheck disable=SC2329,SC2034

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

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

# The wrapper execs the account writer, which in a build is an executable store
# path. The source in scripts/ is not executable, so it gets a shim rather than
# a chmod that would only matter to this suite.
SHIM_DIR="$(mktemp -d)"
trap 'rm -rf "$SHIM_DIR"' EXIT
cat >"$SHIM_DIR/spike-account" <<EOF
#!/usr/bin/env bash
exec bash "$REPO_ROOT/scripts/spike-account.sh" "\$@"
EOF
chmod +x "$SHIM_DIR/spike-account"

# Runs sandbox_main in a subshell so a failing case cannot take the suite with
# it. The EXIT trap is installed inside that subshell, which is what makes the
# account row observable here at all.
#
# STUB_* env vars redefine the collaborators that need a VM. Each is redefined
# after the source, so the real definition is what is being replaced rather than
# something the suite invented alongside it.
run_sandbox() {
  (
    set -euo pipefail
    # The signal case has to kill this subshell specifically — it is the one
    # holding the trap — rather than an ancestor or a process group that may or
    # may not contain it.
    if [[ -n ${SANDBOX_TEST_PIDFILE:-} ]]; then
      echo "$BASHPID" >"$SANDBOX_TEST_PIDFILE"
    fi
    export SANDBOX_LIMA_YAML="$SCRIPT_DIR/lima.yaml"
    export SPIKE_ACCOUNT="$SHIM_DIR/spike-account"
    # Long enough and shaped right to clear the token checks. Overridable, so a
    # case can supply a token the checks refuse. It never leaves the process.
    export CLAUDE_CODE_OAUTH_TOKEN="${CLAUDE_CODE_OAUTH_TOKEN:-sk-ant-oat-0000000000000000000000000000000000000000}"
    # A case that forgets to say how the run ends would otherwise poll for the
    # production default of two hours.
    export SANDBOX_RUN_TIMEOUT="${SANDBOX_RUN_TIMEOUT:-5}"
    export SANDBOX_POLL_INTERVAL="${SANDBOX_POLL_INTERVAL:-1}"
    # Cases opt in to a push token. Inheriting one would make the absent-token
    # case pass against a value that was present, and would write an operator's
    # real credential into a log under /tmp.
    [[ -n ${STUB_KEEP_PUSH_TOKEN:-} ]] || unset BARBAROSA_PUSH_TOKEN
    # Same reasoning as the push token above: an operator with either of these
    # exported would otherwise run a different suite than CI does, and the cases
    # that assert the lima default would fail on their machine alone.
    [[ -n ${STUB_KEEP_PROVIDER:-} ]] || unset SANDBOX_PROVIDER SANDBOX_DROPLET_IP
    # Both, in the order the package concatenates them: the DigitalOcean
    # provider below is written against the droplet primitives.
    # shellcheck source=../../../scripts/secret-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/secret-lib.sh"
    # shellcheck source=../../../scripts/droplet-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/droplet-lib.sh"
    # shellcheck source=./sandbox-lib.sh disable=SC1091
    source "$SCRIPT_DIR/sandbox-lib.sh"
    cd "${SANDBOX_TEST_REPO:-$REPO_ROOT}"

    # Every stub below is called by the sourced library rather than from this
    # file, and ACCOUNT_COMMITS is read by its exit handler.
    #
    # Preparation is stubbed for every case except the ones about bringing a
    # worker up, which is the behaviour they are there to exercise.
    if [[ -z ${STUB_REAL_PREPARE:-} ]]; then
      sandbox_prepare_worker() { :; }
    fi
    sandbox_pull_capture() {
      PULLED_RESULT_ROW=""
      if [[ -n ${STUB_RESULT_SUBTYPE:-} ]]; then
        mkdir -p "$1/runs/result"
        jq -n --arg subtype "$STUB_RESULT_SUBTYPE" \
          '{subtype: $subtype}' >"$1/runs/result/row.json"
        PULLED_RESULT_ROW="$1/runs/result/row.json"
      fi
      return "${STUB_CAPTURE_RC:-0}"
    }
    sandbox_pull_branch() {
      ACCOUNT_COMMITS="${STUB_COMMITS:-0}"
      # The branch fetch and the seeding push are the two largest transfers of
      # a run and both go through this, so what git is told to use is worth
      # recording. Taken here because it is the last thing to run, and so it
      # sees whatever preparing the worker settled on.
      [[ -z ${STUB_GIT_SSH_LOG:-} ]] || sandbox_git_ssh_command >"$STUB_GIT_SSH_LOG"
    }
    sandbox_seed_project() { return "${STUB_SEED_RC:-0}"; }

    # The only collaborator stubbed on the paths under test, so the launch and
    # the wait loop are the real ones — including where they stamp the start
    # time and set the ending. Stubbing those two functions instead would leave
    # the suite asserting against its own copy of the behaviour.
    #
    # Calls are told apart by content rather than by call order, which survives
    # the wrapper being reordered: `setsid` appears only in the launch, and
    # `.exit_code` only in the wait.
    # Records every doctl call and reaches DigitalOcean in none of them. A
    # function rather than a script on PATH, because `command -v` finds a
    # function too and that is what the provider check asks.
    #
    # A droplet is listed only once a create has happened, so one stub answers
    # both the question the wrapper asks before creating -- is one left from an
    # earlier run -- and the read-back it makes afterwards.
    stub_created="$SHIM_DIR/created.$BASHPID"
    rm -f "$stub_created"
    [[ -z ${STUB_DROPLET_EXISTS:-} ]] || : >"$stub_created"
    doctl() {
      printf '%s\n' "$*" >>"${STUB_DOCTL_LOG:-/dev/null}"
      case "$*" in
        *"droplet create"*)
          # The user-data holds the host key and is removed with the run, so a
          # case that wants to read it has to take a copy as it goes past.
          if [[ -n ${STUB_USERDATA_COPY:-} ]]; then
            local args=("$@") i
            for ((i = 0; i < ${#args[@]}; i++)); do
              [[ ${args[i]} == --user-data-file ]] || continue
              cp "${args[i + 1]}" "$STUB_USERDATA_COPY"
            done
          fi
          [[ -n ${STUB_CREATE_LEAVES_NOTHING:-} ]] || : >"$stub_created"
          return "${STUB_CREATE_RC:-0}"
          ;;
        *"droplet list"*)
          [[ -e $stub_created ]] || return 0
          # The columns doctl prints, in the order the wrapper asks for them.
          # INSTANCE is read at call time, so the row names whichever label the
          # case is running under.
          printf '%s    %s    %s\n' "${STUB_DROPLET_ID:-12345}" "$INSTANCE" \
            "${STUB_DROPLET_ADDRESS-198.51.100.9}"
          ;;
        *"droplet delete"*)
          # A destroyed droplet stops being listed, which is what lets --reset
          # clear a leftover and then create in its place.
          [[ -n ${STUB_DELETE_RC:-} ]] || rm -f "$stub_created"
          return "${STUB_DELETE_RC:-0}"
          ;;
      esac
    }

    # The readiness probe reaches the droplet through the provider's own ssh
    # rather than through sandbox_ssh, so ssh itself is shadowed: without this a
    # droplet case would open a connection to an address nobody owns. Its
    # arguments are what say whether the machine answering gets verified, so
    # they are recorded rather than discarded.
    ssh() {
      # Joined into a plain string first: ${*##…} applies the removal to each
      # argument in turn rather than to the whole command line.
      local invocation="$*"
      printf '%s\n' "$invocation" >>"${STUB_SSH_LOG:-/dev/null}"
      if [[ -n ${STUB_KNOWN_HOSTS_COPY:-} && $invocation == *UserKnownHostsFile=* ]]; then
        local known_hosts="${invocation##*UserKnownHostsFile=}"
        known_hosts="${known_hosts%% *}"
        [[ $known_hosts == /dev/null ]] || cp "$known_hosts" "$STUB_KNOWN_HOSTS_COPY"
      fi
      return "${STUB_PROBE_RC:-0}"
    }

    sandbox_ssh() {
      # Order matters: the launch command names the runner script too, so the
      # setsid arm has to win before the runner-write arm is considered.
      case "$*" in
        *setsid*)
          # Lets the signal case wait for the launch to have happened instead of
          # sleeping and hoping.
          [[ -z ${STUB_LAUNCHED_FILE:-} ]] || : >"$STUB_LAUNCHED_FILE"
          # The launch is the one call carrying secrets. Recording its stdin and
          # its arguments is what lets a case assert where they went.
          #
          # Drained even when nothing is recording it. The wrapper pipes two
          # secrets in, so a stub that returns without reading races printf into
          # SIGPIPE; under pipefail that reads as a failed launch, in whichever
          # case happened to lose the race. That made the whole suite fail about
          # one run in eight, on a different assertion each time.
          if [[ -n ${STUB_LAUNCH_STDIN:-} ]]; then
            cat >"$STUB_LAUNCH_STDIN"
          else
            cat >/dev/null
          fi
          [[ -z ${STUB_LAUNCH_ARGV:-} ]] || printf '%s\n' "$*" >"$STUB_LAUNCH_ARGV"
          return "${STUB_LAUNCH_RC:-0}"
          ;;
        *spike-runner*)
          # The runner body names the working tree the session is dropped into,
          # which nothing else the wrapper sends does.
          [[ -z ${STUB_RUNNER_STDIN:-} ]] || cat >"$STUB_RUNNER_STDIN"
          return "${STUB_RUNNER_WRITE_RC:-0}"
          ;;
        *.exit_code*) printf '%s' "${STUB_EXIT_CODE:-}" ;;
        *) echo "/guest/home" ;;
      esac
    }

    sandbox_main "$@"
  ) >/dev/null 2>&1
}

# Every case that gets past the preflight needs a clean worktree, which this
# suite cannot promise of the repository it lives in: it runs while the change
# it tests is uncommitted. Those cases use a scratch clone, where the worktree
# is clean by construction and flake.nix is a committed file the preflight will
# accept as a task.
CLEAN_REPO="$(mktemp -d)/clone"
git clone -q "$REPO_ROOT" "$CLEAN_REPO" 2>/dev/null

run_sandbox_clean() {
  SANDBOX_TEST_REPO="$CLEAN_REPO" run_sandbox \
    --task-file "$CLEAN_REPO/flake.nix" \
    --model sonnet --permission-mode bypassPermissions --max-budget-usd 1 "$@"
}

# Reads the single row a case produced.
row_of() {
  local dir="$1"
  [[ -f "$dir/account.jsonl" ]] || return 1
  tail -1 "$dir/account.jsonl"
}

# --- A run that never started ----------------------------------------------
#
# The preflight refuses before any VM is built, so nothing here touches Lima.
# What matters is that refusing still produces a row: a reader has to be able
# to tell this from a run that happened and did nothing.

out_dir="$(mktemp -d)"
rc=0
run_sandbox --label acct-test-01 --task-file "$out_dir/no-such-task.md" \
  --model sonnet --permission-mode bypassPermissions \
  --max-budget-usd 1 --out-dir "$out_dir" || rc=$?

assert_eq "a refused run still exits non-zero" "2" "$rc"
account="$out_dir/account.jsonl"

if [[ -f $account ]]; then
  _pass "a run that never started leaves an account row"
  row="$(tail -1 "$account")"
  assert_eq "the ending says no run happened" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
  assert_eq "the label is recorded" "acct-test-01" "$(jq -r .label <<<"$row")"
  assert_eq "no start time is claimed" "null" "$(jq -r .started_at <<<"$row")"
  assert_eq "no commit count is claimed" "null" "$(jq -r .commits <<<"$row")"
  assert_contains "the reason is carried" "task file not found" "$(jq -r .detail <<<"$row")"
  assert_contains "the branch it would have used is named" "spike/acct-test-01" "$(jq -r .branch <<<"$row")"
else
  _fail "a run that never started leaves an account row" "$account exists" "missing"
fi
rm -rf "$out_dir"

# --- The account survives a failure that is not the run's ------------------
#
# An invalid label is refused after the account is armed but before a worker
# name exists, so the row has to tolerate the fields it cannot fill.

out_dir="$(mktemp -d)"
rc=0
run_sandbox --label "not a label" --task-file "$REPO_ROOT/flake.nix" \
  --model sonnet --permission-mode bypassPermissions \
  --max-budget-usd 1 --out-dir "$out_dir" || rc=$?

account="$out_dir/account.jsonl"
if [[ -f $account ]]; then
  _pass "a rejected label still leaves an account row"
  assert_contains "the reason names the label rule" "--label must match" \
    "$(jq -r .detail <"$account")"
else
  _fail "a rejected label still leaves an account row" "$account exists" "missing"
fi
rm -rf "$out_dir"

# --- A token that expired before the run ------------------------------------
#
# The likeliest way for an unattended wrapper to produce no run at all, and the
# reason the account is armed before the token is checked rather than after.

out_dir="$(mktemp -d)"
CLAUDE_CODE_OAUTH_TOKEN="sk-ant-api-not-a-subscription-token-aaaaaaaaaaaa" \
  run_sandbox_clean --label acct-badtoken --out-dir "$out_dir" || true
if row="$(row_of "$out_dir")"; then
  _pass "a refused token still leaves an account row"
  assert_eq "the ending says no run happened" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
  assert_contains "the reason names the token" "API key" "$(jq -r .detail <<<"$row")"
else
  _fail "a refused token still leaves an account row" "row" "missing"
fi
rm -rf "$out_dir"

# --- A run that finished --------------------------------------------------

out_dir="$(mktemp -d)"
STUB_EXIT_CODE=0 STUB_COMMITS=3 run_sandbox_clean --label acct-ok --out-dir "$out_dir" || true
if row="$(row_of "$out_dir")"; then
  _pass "a finished run leaves a row"
  assert_eq "the ending is RunFinished" "RunFinished" "$(jq -r .ending <<<"$row")"
  assert_eq "the exit code is recorded" "0" "$(jq -r .exit_code <<<"$row")"
  assert_eq "the commit count reaches the row" "3" "$(jq -r .commits <<<"$row")"
  assert_eq "a launched run has a start time" "false" "$(jq -r '.started_at == null' <<<"$row")"
  # The provider cases pin sandbox_worker_id on its own; this is the wiring
  # between it and the row, which is the half that was actually wrong before.
  assert_eq "the row names the worker it ran on" "lima:barbarosa-worker-acct-ok" \
    "$(jq -r .worker <<<"$row")"
else
  _fail "a finished run leaves a row" "row" "missing"
fi
rm -rf "$out_dir"

# --- A run that failed ------------------------------------------------------

out_dir="$(mktemp -d)"
STUB_EXIT_CODE=1 STUB_COMMITS=0 run_sandbox_clean --label acct-fail --out-dir "$out_dir" || true
row="$(row_of "$out_dir")" || row=""
assert_eq "a failed run is RunCrashed" "RunCrashed" "$(jq -r .ending <<<"$row")"
assert_eq "its exit code is kept verbatim" "1" "$(jq -r .exit_code <<<"$row")"

out_dir="$(mktemp -d)"
STUB_EXIT_CODE=1 STUB_RESULT_SUBTYPE=error_max_budget_usd \
  run_sandbox_clean --label acct-allowance-ceiling --out-dir "$out_dir" || true
row="$(row_of "$out_dir")" || row=""
assert_eq "a model budget stop is named as the allowance ceiling" \
  "AllowanceCeilingReached: model budget reached 1 USD" \
  "$(jq -r .detail <<<"$row")"

# --- A launch that never took ----------------------------------------------
#
# The marker file from the previous run under this label is still on the guest,
# so a wrapper that falls through into the wait reads yesterday's exit code and
# calls a run that never started a success.

out_dir="$(mktemp -d)"
STUB_LAUNCH_RC=255 STUB_EXIT_CODE=0 run_sandbox_clean --label acct-nolaunch --out-dir "$out_dir" || true
row="$(row_of "$out_dir")" || row=""
assert_eq "a failed launch is not a finished run" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
assert_eq "it claims no start time" "null" "$(jq -r .started_at <<<"$row")"
assert_eq "it claims no exit code" "null" "$(jq -r .exit_code <<<"$row")"

# --- A runner that could not be written -------------------------------------
#
# The step before the launch. It fails silently on a full or read-only guest,
# and the launch that follows exits 0 regardless, because the job it starts is
# detached — so an unchecked write leaves the wrapper polling for a marker
# nothing will ever produce.

out_dir="$(mktemp -d)"
STUB_RUNNER_WRITE_RC=1 STUB_EXIT_CODE=0 \
  run_sandbox_clean --label acct-norunner --out-dir "$out_dir" || true
row="$(row_of "$out_dir")" || row=""
assert_eq "a runner that never landed is not a finished run" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
assert_eq "and claims no start time" "null" "$(jq -r .started_at <<<"$row")"

# --- A wrapper that stopped watching ---------------------------------------

out_dir="$(mktemp -d)"
SANDBOX_RUN_TIMEOUT=0 run_sandbox_clean --label acct-timeout --out-dir "$out_dir" || true
row="$(row_of "$out_dir")" || row=""
assert_eq "an expired wait is not an ending of the run" "WrapperStoppedWatching" "$(jq -r .ending <<<"$row")"
assert_eq "the job it left running has a start time" "false" "$(jq -r '.started_at == null' <<<"$row")"

out_dir="$(mktemp -d)"
pidfile="$(mktemp)"
launched="$(mktemp -u)"
{
  SANDBOX_CLOUD_DEADLINE_DETAIL="CloudCostCeilingReached: the run reached its cloud deadline" \
    SANDBOX_TEST_PIDFILE="$pidfile" STUB_LAUNCHED_FILE="$launched" \
    STUB_EXIT_CODE="" SANDBOX_POLL_INTERVAL=1 SANDBOX_RUN_TIMEOUT=60 \
    run_sandbox_clean --label acct-cloud-ceiling --out-dir "$out_dir" &
  job=$!
  for _ in $(seq 1 100); do
    [[ -e $launched && -s $pidfile ]] && break
    sleep 0.1
  done
  kill -TERM "$(cat "$pidfile")" || true
  wait "$job" || true
} 2>/dev/null
rm -f "$pidfile" "$launched"
row="$(row_of "$out_dir")" || row=""
assert_eq "a cloud-cost ceiling is named in the account" \
  "CloudCostCeilingReached: the run reached its cloud deadline" \
  "$(jq -r .detail <<<"$row")"

cloud_deadline_state() {
  local ending="$1" detail="$2"
  (
    set -euo pipefail
    # shellcheck source=./sandbox-lib.sh disable=SC1091
    source "$SCRIPT_DIR/sandbox-lib.sh"
    ACCOUNT_ENDING="$ending"
    ACCOUNT_DETAIL="$detail"
    SANDBOX_CLOUD_DEADLINE_DETAIL="CloudCostCeilingReached"
    sandbox_record_cloud_deadline
    printf '%s|%s' "$ACCOUNT_ENDING" "$ACCOUNT_DETAIL"
  )
}
assert_eq "a deadline before launch preserves RunNeverStarted" \
  "RunNeverStarted|CloudCostCeilingReached" \
  "$(cloud_deadline_state RunNeverStarted '')"
assert_eq "a deadline during collection preserves the run result" \
  "RunFinished|AllowanceCeilingReached; CloudCostCeilingReached" \
  "$(cloud_deadline_state RunFinished AllowanceCeilingReached)"

# --- A wrapper killed mid-run ----------------------------------------------
#
# The case the whole feature exists for: the terminal dies while the detached
# job runs on. The row must not say nothing started over a start time that says
# something did.

out_dir="$(mktemp -d)"
pidfile="$(mktemp)"
launched="$(mktemp -u)"
# Grouped with stderr discarded so bash's "Terminated" job notice does not land
# in the suite's output. No assertion runs inside, so nothing is hidden by it.
{
  SANDBOX_TEST_PIDFILE="$pidfile" STUB_LAUNCHED_FILE="$launched" STUB_EXIT_CODE="" \
    SANDBOX_POLL_INTERVAL=1 SANDBOX_RUN_TIMEOUT=60 \
    run_sandbox_clean --label acct-signal --out-dir "$out_dir" &
  job=$!

  # Wait for the launch to have stamped the start time, then kill the subshell
  # holding the trap. Polling rather than sleeping keeps the case honest on a
  # loaded machine.
  for _ in $(seq 1 100); do
    [[ -e $launched && -s $pidfile ]] && break
    sleep 0.1
  done
  sleep 1
  kill -TERM "$(cat "$pidfile")" || true
  wait "$job" || true
} 2>/dev/null
rm -f "$pidfile" "$launched"

if row="$(row_of "$out_dir")"; then
  _pass "a wrapper killed mid-run still leaves a row"
  assert_eq "it does not claim nothing started" "WrapperStoppedWatching" "$(jq -r .ending <<<"$row")"
else
  _fail "a wrapper killed mid-run still leaves a row" "row" "missing"
fi
rm -rf "$out_dir"

# --- Warming is not a run ---------------------------------------------------

out_dir="$(mktemp -d)"
run_sandbox_clean --label acct-warm --out-dir "$out_dir" --warm || true
assert_eq "warming writes no row" "0" "$([[ -f "$out_dir/account.jsonl" ]] && wc -l <"$out_dir/account.jsonl" || echo 0)"

# Seeding is on the warm path, unlike a launch, so this one can actually fail.
out_dir="$(mktemp -d)"
STUB_SEED_RC=1 run_sandbox_clean --label acct-warmfail --out-dir "$out_dir" --warm || true
assert_eq "a warm that fails partway writes no row either" "0" \
  "$([[ -f "$out_dir/account.jsonl" ]] && wc -l <"$out_dir/account.jsonl" || echo 0)"

# --- Rejoining a detached run -----------------------------------------------
#
# --attach never launches, so nothing on that path sets an ending until the
# wait returns. A wrapper that gives up here must not report that nothing ran.

out_dir="$(mktemp -d)"
STUB_EXIT_CODE="" SANDBOX_RUN_TIMEOUT=0 \
  run_sandbox_clean --label acct-attach-timeout --out-dir "$out_dir" --attach || true
row="$(row_of "$out_dir")" || row=""
assert_eq "an attach that gives up did not find nothing running" \
  "WrapperStoppedWatching" "$(jq -r .ending <<<"$row")"

out_dir="$(mktemp -d)"
STUB_EXIT_CODE=0 STUB_COMMITS=2 \
  run_sandbox_clean --label acct-attach-ok --out-dir "$out_dir" --attach || true
row="$(row_of "$out_dir")" || row=""
assert_eq "an attach that collects an ending records it" "RunFinished" "$(jq -r .ending <<<"$row")"
assert_eq "and claims no start time of its own" "null" "$(jq -r .started_at <<<"$row")"

# --- A worktree with uncommitted work ---------------------------------------
#
# The guest only ever sees pushed commits, so the wrapper refuses. The refusal
# has to reach the account like every other one.

out_dir="$(mktemp -d)"
# A tracked file, not a new one: the check passes --untracked-files=no, because
# the guest is seeded from a push and untracked files were never going to travel.
printf '\n# dirty\n' >>"$CLEAN_REPO/.gitignore"
run_sandbox_clean --label acct-dirty --out-dir "$out_dir" || true
git -C "$CLEAN_REPO" checkout -q -- .gitignore
row="$(row_of "$out_dir")" || row=""
assert_contains "a dirty worktree is refused with a readable reason" \
  "uncommitted changes" "$(jq -r .detail <<<"$row")"

# --- A capture lost after the run already ended -----------------------------
#
# The run ended for a reason of its own before the wrapper failed to collect
# it. Replacing that reason with the wrapper's own failure throws away the
# answer, so the ending stands and only the detail changes.

out_dir="$(mktemp -d)"
STUB_EXIT_CODE=0 STUB_CAPTURE_RC=1 \
  run_sandbox_clean --label acct-nocapture --out-dir "$out_dir" || true
row="$(row_of "$out_dir")" || row=""
assert_eq "a lost capture does not overwrite how the run ended" "RunFinished" "$(jq -r .ending <<<"$row")"
assert_contains "and the loss is recorded as the detail" "capture was lost" "$(jq -r .detail <<<"$row")"

# --- How the two secrets reach the guest ------------------------------------
#
# A8 is the claim that the push credential inherits A6's property by being
# delivered the same way. These cases assert the delivery rather than the claim:
# both secrets go down the launch's stdin, and neither appears in the command
# the launch is made with.

out_dir="$(mktemp -d)"
stdin_log="$(mktemp)"
argv_log="$(mktemp)"
STUB_KEEP_PUSH_TOKEN=yes \
  CLAUDE_CODE_OAUTH_TOKEN="sk-ant-oat-SUBSCRIPTIONSECRET0000000000000000000000" \
  BARBAROSA_PUSH_TOKEN="ghs_PUSHSECRET" \
  STUB_LAUNCH_STDIN="$stdin_log" STUB_LAUNCH_ARGV="$argv_log" \
  STUB_EXIT_CODE=0 run_sandbox_clean --label acct-secrets --out-dir "$out_dir" || true

delivered="$(cat "$stdin_log")"
launched_with="$(cat "$argv_log")"

assert_contains "the subscription token crosses on stdin" "sk-ant-oat-SUBSCRIPTIONSECRET" "$delivered"
assert_contains "the push token crosses on stdin too" "ghs_PUSHSECRET" "$delivered"
assert_eq "one secret per line, in order" "sk-ant-oat-SUBSCRIPTIONSECRET0000000000000000000000 ghs_PUSHSECRET" \
  "$(head -2 "$stdin_log" | tr '\n' ' ' | sed 's/ $//')"

assert_excludes "the subscription token is not in the launch command" "SUBSCRIPTIONSECRET" "$launched_with"
assert_excludes "the push token is not in the launch command either" "PUSHSECRET" "$launched_with"

rm -f "$stdin_log" "$argv_log"; rm -rf "$out_dir"

# Without a push token the line is still sent, so the guest's second read cannot
# swallow something meant for another purpose.
out_dir="$(mktemp -d)"
stdin_log="$(mktemp)"
STUB_LAUNCH_STDIN="$stdin_log" STUB_EXIT_CODE=0 \
  run_sandbox_clean --label acct-nopush --out-dir "$out_dir" || true
assert_eq "an absent push token still sends its line" "2" "$(wc -l <"$stdin_log")"
rm -f "$stdin_log"; rm -rf "$out_dir"

# --- The credential helper the guest is given --------------------------------
#
# The one genuinely fragile string in the delivery: it passes through a
# double-quoted host string, ssh, the guest's shell, a git config value, and
# finally `sh -c` when git runs it. Every other case stubs seeding out, so
# without this the escaping has no coverage at all — and the failure it would
# hide is the token being expanded on the host and written into the guest's
# .git/config, which is the exact thing the helper exists to avoid.

seed_cmd="$(
  set -uo pipefail
  # shellcheck source=./sandbox-lib.sh disable=SC1091
  source "$SCRIPT_DIR/sandbox-lib.sh"
  BARBAROSA_PUSH_TOKEN="ghs_MUSTNOTAPPEAR"
  GUEST_PROJECT_DIR=/guest/project
  WORK_BRANCH=spike/x
  GIT_AUTHOR_NAME=w
  GIT_AUTHOR_EMAIL=w@example.invalid
  # Interpolated into the push target by the caller, before any stub is reached.
  INSTANCE=test-worker
  PROJECT_ROOT=/does/not/matter
  # Both channels the seeding uses. The push is a real git command against a
  # lima host that does not exist here, so it is replaced rather than left to
  # fail.
  sandbox_ssh() { printf '%s\n' "$*"; }
  sandbox_git_ssh() { :; }
  sandbox_seed_project 2>/dev/null
)" || true

# shellcheck disable=SC2016  # the literal is the point: it must not expand
assert_contains "the helper reads the token by name, not by value" \
  'password=$BARBAROSA_PUSH_TOKEN' "$seed_cmd"
assert_excludes "the token is not expanded into the guest's config" \
  "ghs_MUSTNOTAPPEAR" "$seed_cmd"
assert_contains "the helper is bound to github.com rather than every host" \
  "credential.https://github.com.helper" "$seed_cmd"

# A newline in either secret would desynchronise the pair on the guest.
out_dir="$(mktemp -d)"
rc=0
STUB_KEEP_PUSH_TOKEN=yes BARBAROSA_PUSH_TOKEN="ghs_first
ghs_second" run_sandbox_clean --label acct-badpush --out-dir "$out_dir" || rc=$?
assert_eq "a multi-line push token is refused" "2" "$rc"
row="$(row_of "$out_dir")" || row=""
assert_eq "and the refusal is accounted for" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
rm -rf "$out_dir"

# A carriage return survives `read` and is invisible in a terminal, so it would
# otherwise reach GitHub as part of the token and come back as a bare 401.
out_dir="$(mktemp -d)"
rc=0
STUB_KEEP_PUSH_TOKEN=yes BARBAROSA_PUSH_TOKEN=$'ghs_crlf\r' \
  run_sandbox_clean --label acct-crpush --out-dir "$out_dir" || rc=$?
assert_eq "a carriage return in the push token is refused" "2" "$rc"
rm -rf "$out_dir"

out_dir="$(mktemp -d)"
rc=0
STUB_KEEP_PUSH_TOKEN=yes BARBAROSA_PUSH_TOKEN=" ghs_padded " \
  run_sandbox_clean --label acct-wspush --out-dir "$out_dir" || rc=$?
assert_eq "surrounding whitespace in the push token is refused" "2" "$rc"
rm -rf "$out_dir"

# --- Which worker the transport talks to ------------------------------------
#
# The wrapper reaches a worker over the operations the library's provider
# section names. Everything else in it is the same whether that worker is a Lima
# VM on the laptop or a droplet in a data centre.
#
# These cases pin that boundary by calling the operations directly. Neither kind
# of worker has to exist: what is under test is which command would be run, not
# what it would return. `ssh` itself is shadowed rather than left real, so the
# transport that actually carries the token can be asserted on its argv.

provider_probe() {
  local provider="$1" fn="$2"
  shift 2
  (
    set -uo pipefail
    # Distinguishes an unset provider from one set to the empty string. They
    # take different branches of ${SANDBOX_PROVIDER:-lima}, and only the unset
    # one is what a plain invocation actually does.
    if [[ -z $provider ]]; then
      unset SANDBOX_PROVIDER
    else
      # The subshell is what keeps one case's provider out of the next one's.
      # shellcheck disable=SC2030
      export SANDBOX_PROVIDER="$provider"
    fi
    export SANDBOX_DROPLET_IP=198.51.100.7
    # Both, in the order the package concatenates them: the DigitalOcean
    # provider below is written against the droplet primitives.
    # shellcheck source=../../../scripts/secret-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/secret-lib.sh"
    # shellcheck source=../../../scripts/droplet-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/droplet-lib.sh"
    # shellcheck source=./sandbox-lib.sh disable=SC1091
    source "$SCRIPT_DIR/sandbox-lib.sh"
    INSTANCE=test-worker
    # shellcheck disable=SC2329  # called by the sourced library, not from here
    ssh() { printf '%s\n' "$*"; }
    "$fn" "$@"
  ) 2>&1
}

assert_eq "lima addresses a guest path through its own ssh alias" \
  "lima-test-worker:/guest/project" \
  "$(provider_probe lima sandbox_guest_url /guest/project)"

assert_eq "digitalocean addresses the same path at the droplet" \
  "worker@198.51.100.7:/guest/project" \
  "$(provider_probe digitalocean sandbox_guest_url /guest/project)"

# An unset SANDBOX_PROVIDER has to keep meaning Lima. Every recorded spike run
# so far was launched without one, and a default that moved would point those
# invocations at a droplet.
assert_eq "an unnamed provider is still lima" \
  "lima-test-worker:/guest/project" \
  "$(provider_probe "" sandbox_guest_url /guest/project)"

# git has to reach the worker the same way the shell does, or seeding pushes to
# one machine and the run happens on another.
assert_contains "git reaches a lima guest through lima's ssh config" \
  ".lima/test-worker/ssh.config" \
  "$(provider_probe lima sandbox_git_ssh_command)"

# provider_probe names a droplet by address, which is the operator's-droplet
# case: its host key is one this wrapper never chose, so there is nothing to
# check against and nothing worth writing to their known_hosts either -- the
# address will belong to a different machine soon enough. The pinned case is
# further down, where a droplet is created.
assert_contains "the operator's droplet is reached without recording its host key" \
  "UserKnownHostsFile=/dev/null" \
  "$(provider_probe digitalocean sandbox_git_ssh_command)"

# The wrapper prints this when a capture is stranded or a wait expires. Naming
# limactl for a droplet sends the operator to a tool that has never heard of it.
assert_contains "a stranded lima run is recovered with limactl" \
  "limactl shell test-worker" \
  "$(provider_probe lima sandbox_shell_hint)"

assert_contains "a stranded droplet run is recovered over ssh" \
  "198.51.100.7" \
  "$(provider_probe digitalocean sandbox_shell_hint)"

# The shell is the one operation that carries both secrets, so what it invokes
# matters more than the four printf operations above. Asserted on argv rather
# than trusted, because every property here is a bare ssh flag that would fail
# silently: a pty would echo the token into the host's scrollback, and the wrong
# user would land the run somewhere it has no business being.
lima_shell="$(provider_probe lima sandbox_ssh whoami)"
assert_contains "a lima shell refuses a pty" "-T" "$lima_shell"
assert_contains "and goes through lima's own ssh config" \
  ".lima/test-worker/ssh.config" "$lima_shell"
assert_contains "and addresses lima's host alias" "lima-test-worker" "$lima_shell"

droplet_shell="$(provider_probe digitalocean sandbox_ssh whoami)"
assert_contains "a droplet shell refuses a pty too" "-T" "$droplet_shell"
# Never root: Claude Code refuses --dangerously-skip-permissions there, which
# is what bypassPermissions asks for, so a session connected as root exits
# before it can touch the repository.
assert_contains "and connects as the unprivileged account, never as root" \
  "worker@198.51.100.7" "$droplet_shell"
assert_contains "and does not record the operator's droplet's host key" \
  "UserKnownHostsFile=/dev/null" "$droplet_shell"
assert_contains "and carries the command it was given" "whoami" "$droplet_shell"

# The account is the instrument every other guard is read with, so a row that
# names the wrong machine is worse than one that names none. Several labels can
# share a droplet, and a per-label name would report them as isolated.
assert_eq "a lima run is accounted against its own VM" \
  "lima:test-worker" "$(provider_probe lima sandbox_worker_id)"
assert_eq "a droplet run is accounted against the droplet, not the label" \
  "digitalocean:198.51.100.7" "$(provider_probe digitalocean sandbox_worker_id)"

# --- A provider that cannot be honoured -------------------------------------
#
# Selecting the worker is the first thing that can be wrong and the last thing
# that announces itself: every one of these fails by contacting the wrong
# machine, or none, which reads downstream as a run that did nothing.

out_dir="$(mktemp -d)"
rc=0
STUB_KEEP_PROVIDER=yes SANDBOX_PROVIDER=nonesuch run_sandbox_clean --label acct-badprovider --out-dir "$out_dir" || rc=$?
assert_eq "an unknown provider is refused" "2" "$rc"
row="$(row_of "$out_dir")" || row=""
assert_eq "and the refusal is accounted for" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
assert_contains "and the reason names the setting" "SANDBOX_PROVIDER" "$(jq -r .detail <<<"$row")"
rm -rf "$out_dir"

# Without an address the wrapper creates its own droplet, and creating one needs
# to be told what to create it from. A default image would be a guess at which
# machine to start, and the wrong guess is indistinguishable downstream from a
# run that did nothing.
out_dir="$(mktemp -d)"
rc=0
STUB_KEEP_PROVIDER=yes SANDBOX_PROVIDER=digitalocean SANDBOX_DROPLET_IP='' \
  SANDBOX_DROPLET_IMAGE='' SANDBOX_DROPLET_SSH_KEYS=07:0a \
  run_sandbox_clean --label acct-noimage --out-dir "$out_dir" || rc=$?
assert_eq "creating a droplet without an image is refused" "2" "$rc"
row="$(row_of "$out_dir")" || row=""
assert_eq "and reads as a run that never happened" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
assert_contains "and the reason names the image" "SANDBOX_DROPLET_IMAGE" "$(jq -r .detail <<<"$row")"
rm -rf "$out_dir"

# A droplet created without a key is unreachable over SSH and can only be
# destroyed, so the run is refused before the bill starts rather than after.
out_dir="$(mktemp -d)"
rc=0
STUB_KEEP_PROVIDER=yes SANDBOX_PROVIDER=digitalocean SANDBOX_DROPLET_IP='' \
  SANDBOX_DROPLET_IMAGE=241283645 SANDBOX_DROPLET_SSH_KEYS='' \
  run_sandbox_clean --label acct-nokey --out-dir "$out_dir" || rc=$?
assert_eq "creating a droplet without an ssh key is refused" "2" "$rc"
row="$(row_of "$out_dir")" || row=""
assert_contains "and the reason names the key" "SANDBOX_DROPLET_SSH_KEYS" "$(jq -r .detail <<<"$row")"
rm -rf "$out_dir"

# --- A droplet the wrapper creates and destroys -----------------------------
#
# A Lima VM is created by limactl and outlives its run at no cost. A droplet
# bills by the hour, so the wrapper creates one for the run and destroys it on
# the way out. It destroys only what it created: a droplet named by
# SANDBOX_DROPLET_IP belongs to the operator, and taking it away is not the
# wrapper's to do.
#
# These cases drive the real preparation rather than stubbing it, since bringing
# a worker up and taking it down is what they are about.

run_sandbox_droplet() {
  (
    export STUB_REAL_PREPARE=yes STUB_KEEP_PROVIDER=yes
    # Set inside the subshell so the cases after this section still run under
    # the default provider, the way a plain invocation does.
    # shellcheck disable=SC2031
    export SANDBOX_PROVIDER=digitalocean
    export SANDBOX_DROPLET_IMAGE=241283645
    export SANDBOX_DROPLET_SSH_KEYS=07:0a:af:c3
    run_sandbox_clean "$@"
  )
}

out_dir="$(mktemp -d)"
doctl_log="$(mktemp)"
STUB_DOCTL_LOG="$doctl_log" STUB_EXIT_CODE=0 \
  run_sandbox_droplet --label acct-create --out-dir "$out_dir" || true
calls="$(cat "$doctl_log")"
row="$(row_of "$out_dir")" || row=""

assert_contains "a run with no address given creates a droplet" \
  "droplet create barbarosa-worker-acct-create" "$calls"
assert_contains "from the image it was told to use" "--image 241283645" "$calls"
assert_contains "and waits for it rather than racing the boot" "--wait" "$calls"
assert_contains "tagged, so a droplet a crash leaves behind can be found" \
  "--tag-name barbarosa-worker" "$calls"
assert_contains "and destroys it on the way out" "droplet delete 12345" "$calls"
# The account is the instrument every guard is read with, and DigitalOcean
# recycles addresses between droplets: two machines weeks apart would otherwise
# record as one worker.
assert_eq "the run is accounted against the droplet id, not its address" \
  "digitalocean:12345" "$(jq -r .worker <<<"$row")"
rm -f "$doctl_log"; rm -rf "$out_dir"

# A droplet the operator named is theirs. Creating a second one would bill twice
# and run somewhere they were not looking; destroying theirs would take away a
# machine they may still want.
out_dir="$(mktemp -d)"
doctl_log="$(mktemp)"
STUB_DOCTL_LOG="$doctl_log" STUB_EXIT_CODE=0 SANDBOX_DROPLET_IP=198.51.100.7 \
  run_sandbox_droplet --label acct-given --out-dir "$out_dir" || true
calls="$(cat "$doctl_log")"
assert_excludes "a droplet the operator named is not created again" "droplet create" "$calls"
assert_excludes "and is not destroyed either" "droplet delete" "$calls"
assert_eq "and is accounted against the address, which is all that names it" \
  "digitalocean:198.51.100.7" "$(jq -r .worker <"$out_dir/account.jsonl")"
rm -f "$doctl_log"; rm -rf "$out_dir"

# A create that reports failure can still have left a droplet running -- doctl
# waits on the create action, and losing that wait does not undo the machine. A
# droplet that exists and is recorded nowhere bills until somebody notices.
out_dir="$(mktemp -d)"
doctl_log="$(mktemp)"
rc=0
STUB_DOCTL_LOG="$doctl_log" STUB_CREATE_RC=1 \
  run_sandbox_droplet --label acct-createfail --out-dir "$out_dir" || rc=$?
calls="$(cat "$doctl_log")"
row="$(row_of "$out_dir")" || row=""
assert_eq "a failed create stops the run" "2" "$rc"
assert_eq "and reads as a run that never happened" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
assert_contains "the droplet it left behind is still destroyed" "droplet delete 12345" "$calls"
rm -f "$doctl_log"; rm -rf "$out_dir"

# The same failure with nothing left running has nothing to destroy, and must
# say so rather than delete an empty id.
out_dir="$(mktemp -d)"
doctl_log="$(mktemp)"
STUB_DOCTL_LOG="$doctl_log" STUB_CREATE_RC=1 STUB_CREATE_LEAVES_NOTHING=yes \
  run_sandbox_droplet --label acct-createnothing --out-dir "$out_dir" || true
calls="$(cat "$doctl_log")"
assert_excludes "a create that left nothing destroys nothing" "droplet delete" "$calls"
assert_contains "and the reason names the create" "create" \
  "$(jq -r .detail <"$out_dir/account.jsonl")"
rm -f "$doctl_log"; rm -rf "$out_dir"

# DigitalOcean allows two droplets to share a name, so a droplet left by an
# earlier run under this label cannot be told apart from the one about to be
# created. Adopting the older one would drive the wrong machine and destroy the
# wrong machine, leaving the new one billing.
out_dir="$(mktemp -d)"
doctl_log="$(mktemp)"
rc=0
STUB_DOCTL_LOG="$doctl_log" STUB_DROPLET_EXISTS=yes \
  run_sandbox_droplet --label acct-leftover --out-dir "$out_dir" || rc=$?
calls="$(cat "$doctl_log")"
assert_eq "a droplet left under this name stops the run" "2" "$rc"
assert_excludes "rather than a second one being created beside it" "droplet create" "$calls"
assert_excludes "or the older one being taken for this run's" "droplet delete" "$calls"
assert_contains "and the reason names the droplet to deal with" "12345" \
  "$(jq -r .detail <"$out_dir/account.jsonl")"
rm -f "$doctl_log"; rm -rf "$out_dir"

# A droplet is active before it is reachable: the boot proof measured 44 seconds
# between the two. Giving up has to destroy it, or the wrapper walks away from a
# machine it started.
out_dir="$(mktemp -d)"
doctl_log="$(mktemp)"
STUB_DOCTL_LOG="$doctl_log" STUB_PROBE_RC=1 SANDBOX_DROPLET_BOOT_TIMEOUT=0 \
  run_sandbox_droplet --label acct-neverready --out-dir "$out_dir" || true
calls="$(cat "$doctl_log")"
row="$(row_of "$out_dir")" || row=""
assert_eq "a droplet that never answers is not a run" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
assert_contains "and it is destroyed rather than left running" "droplet delete 12345" "$calls"
# The row is read to find out which machine a failure happened on, and a run
# that died bringing the droplet up is the case that has one to name.
assert_eq "and the row names the droplet that would not answer" "digitalocean:12345" \
  "$(jq -r .worker <<<"$row")"
rm -f "$doctl_log"; rm -rf "$out_dir"

# The row is what the run is read by, and a destroy that fails is loud but not
# fatal. Losing the row to it would cost the answer as well as the money.
out_dir="$(mktemp -d)"
STUB_DELETE_RC=1 STUB_EXIT_CODE=0 \
  run_sandbox_droplet --label acct-nodestroy --out-dir "$out_dir" || true
row="$(row_of "$out_dir")" || row=""
assert_eq "a destroy that fails does not cost the account row" "RunFinished" "$(jq -r .ending <<<"$row")"
rm -rf "$out_dir"

# A droplet with no address is unreachable, and this is a failure after the
# machine exists rather than before it.
out_dir="$(mktemp -d)"
doctl_log="$(mktemp)"
STUB_DOCTL_LOG="$doctl_log" STUB_DROPLET_ADDRESS='' \
  run_sandbox_droplet --label acct-noipyet --out-dir "$out_dir" || true
calls="$(cat "$doctl_log")"
assert_contains "a droplet with no address is destroyed rather than kept" \
  "droplet delete 12345" "$calls"
assert_contains "and the reason says the address is what is missing" "address" \
  "$(jq -r .detail <"$out_dir/account.jsonl")"
rm -f "$doctl_log"; rm -rf "$out_dir"

# The most expensive failure this feature has: the wrapper is killed while a
# droplet it created is running. Nothing else stops that droplet.
out_dir="$(mktemp -d)"
doctl_log="$(mktemp)"
pidfile="$(mktemp)"
launched="$(mktemp -u)"
{
  SANDBOX_TEST_PIDFILE="$pidfile" STUB_LAUNCHED_FILE="$launched" \
    STUB_DOCTL_LOG="$doctl_log" STUB_EXIT_CODE="" \
    SANDBOX_POLL_INTERVAL=1 SANDBOX_RUN_TIMEOUT=60 \
    run_sandbox_droplet --label acct-killed --out-dir "$out_dir" &
  job=$!
  for _ in $(seq 1 100); do
    [[ -e $launched && -s $pidfile ]] && break
    sleep 0.1
  done
  sleep 1
  kill -TERM "$(cat "$pidfile")" || true
  wait "$job" || true
} 2>/dev/null
rm -f "$pidfile" "$launched"
assert_contains "a wrapper killed mid-run still destroys its droplet" \
  "droplet delete 12345" "$(cat "$doctl_log")"
rm -f "$doctl_log"; rm -rf "$out_dir"

# Both of these need a worker that outlives one run. A droplet created here is
# brought up for this run and destroyed with it, so it holds no run to rejoin
# and no later run to be ready for -- and creating one to answer either would
# bill for a machine that could not do what was asked.
for flag in --warm --attach; do
  out_dir="$(mktemp -d)"
  doctl_log="$(mktemp)"
  rc=0
  STUB_DOCTL_LOG="$doctl_log" \
    run_sandbox_droplet --label "acct-nokeep${flag#--}" --out-dir "$out_dir" "$flag" || rc=$?
  assert_eq "$flag is refused for a droplet created per run" "2" "$rc"
  assert_excludes "and no droplet is created to answer it" "droplet create" "$(cat "$doctl_log")"
  rm -f "$doctl_log"; rm -rf "$out_dir"
done

# The refusal has to send the operator to the flag they typed. Read off the
# attach case, because warming is not a run and so writes no row to read.
out_dir="$(mktemp -d)"
run_sandbox_droplet --label acct-nokeepname --out-dir "$out_dir" --attach || true
assert_contains "and the refusal names the flag that was typed" "--attach" \
  "$(jq -r .detail <"$out_dir/account.jsonl")"
rm -rf "$out_dir"

# --- Verifying the droplet that answers -------------------------------------
#
# That connection carries both of the run's secrets, and nothing on it proved
# the machine answering was the one that had been created. A droplet generates
# its own host key on first boot and DigitalOcean offers no way to read it: no
# console output, and the only channel to the machine is the connection being
# verified. So the wrapper generates the key and hands it over at create.

out_dir="$(mktemp -d)"
doctl_log="$(mktemp)"
ssh_log="$(mktemp)"
git_ssh_log="$(mktemp)"
userdata="$(mktemp)"
known_hosts="$(mktemp)"
STUB_DOCTL_LOG="$doctl_log" STUB_SSH_LOG="$ssh_log" STUB_GIT_SSH_LOG="$git_ssh_log" \
  STUB_USERDATA_COPY="$userdata" STUB_KNOWN_HOSTS_COPY="$known_hosts" \
  STUB_EXIT_CODE=0 \
  run_sandbox_droplet --label acct-hostkey --out-dir "$out_dir" || true
calls="$(cat "$doctl_log")"
probe="$(cat "$ssh_log")"

assert_contains "a droplet is created carrying user-data" "--user-data-file" "$calls"
assert_contains "which holds a host key the wrapper generated" "BEGIN OPENSSH PRIVATE KEY" \
  "$(jq -r '.ssh_host_ed25519_key' "$userdata")"
# It reaches doctl as a path. A private key in argv is the exposure
# spike-audit exists to detect on the guest, and it is no better on this side.
assert_excludes "and never as a value in the create command" "PRIVATE KEY" "$calls"

assert_contains "connections to that droplet verify its host key" \
  "StrictHostKeyChecking=yes" "$probe"
assert_excludes "rather than accepting whatever answers" "StrictHostKeyChecking=no" "$probe"
# The image carries one host key of one type, so an offer of any other type is
# a machine that is not the one that was created.
assert_contains "and will accept only the type that was pinned" \
  "HostKeyAlgorithms=ssh-ed25519" "$probe"
# A pin that also accepts anything in /etc/ssh/ssh_known_hosts is not a pin.
assert_contains "and consults no host keys but the pinned one" \
  "GlobalKnownHostsFile=/dev/null" "$probe"

# The two halves have to be the same key. Asserting each on its own would pass
# on a known_hosts holding the previous run's public key, which is the mistake
# worth catching: it fails closed, so it looks like a broken droplet.
assert_contains "the pinned key is bound to the droplet's address" \
  "198.51.100.9 ssh-ed25519 " "$(cat "$known_hosts")"
sent_key="$(mktemp)"
chmod 600 "$sent_key"
jq -r '.ssh_host_ed25519_key' "$userdata" >"$sent_key"
# Type and key alone on both sides: ssh-keygen carries the comment through from
# the private key, and known_hosts has no comment to carry.
assert_eq "and is derived from the key the droplet was given" \
  "$(ssh-keygen -y -f "$sent_key" | awk '{print $1, $2}')" \
  "$(awk '{print $2, $3}' "$known_hosts")"
rm -f "$sent_key"

# git carries the repository in and the branch out, so it has to be held to the
# same key. Nothing about the pin protects the run if the largest transfers of
# it go over an unverified connection.
git_ssh="$(cat "$git_ssh_log")"
assert_contains "git is held to the pinned key too" "StrictHostKeyChecking=yes" "$git_ssh"
assert_excludes "rather than the unverified default" "StrictHostKeyChecking=no" "$git_ssh"

# The key is the droplet's identity, and the droplet is gone.
key_dir="$(sed -n 's/.*UserKnownHostsFile=\([^ ]*\).*/\1/p' "$ssh_log" | head -1)"
key_dir="${key_dir%/known_hosts}"
if [[ -z $key_dir ]]; then
  _fail "the key material does not outlive the run" "a pinned known_hosts path" "none logged"
else
  assert_eq "and the key material does not outlive the run" "gone" \
    "$([[ -e $key_dir ]] && echo "$key_dir" || echo gone)"
fi
rm -f "$doctl_log" "$ssh_log" "$git_ssh_log" "$userdata" "$known_hosts"; rm -rf "$out_dir"

# A droplet the operator created has a host key this wrapper never saw. There is
# nothing to check it against, and pretending otherwise would refuse every
# connection to a machine that is doing nothing wrong.
out_dir="$(mktemp -d)"
ssh_log="$(mktemp)"
STUB_SSH_LOG="$ssh_log" STUB_EXIT_CODE=0 SANDBOX_DROPLET_IP=198.51.100.7 \
  run_sandbox_droplet --label acct-givenkey --out-dir "$out_dir" || true
assert_contains "the operator's droplet is reached without a pinned key" \
  "StrictHostKeyChecking=no" "$(cat "$ssh_log")"
rm -f "$ssh_log"; rm -rf "$out_dir"

# --reset promises a worker no earlier session has touched, and the one thing
# that can break that promise is a droplet a killed wrapper left running under
# this label. Removing it is what the flag is for.
out_dir="$(mktemp -d)"
doctl_log="$(mktemp)"
STUB_DOCTL_LOG="$doctl_log" STUB_DROPLET_EXISTS=yes STUB_EXIT_CODE=0 \
  run_sandbox_droplet --label acct-resetleft --out-dir "$out_dir" --reset || true
calls="$(cat "$doctl_log")"
assert_contains "a reset destroys the droplet left under this label" \
  "droplet delete 12345" "$calls"
assert_contains "and creates the one the run uses in its place" "droplet create" "$calls"
assert_eq "so the run happens rather than being refused" "RunFinished" \
  "$(jq -r .ending <"$out_dir/account.jsonl")"
rm -f "$doctl_log"; rm -rf "$out_dir"

# The operator's droplet is a different matter: the wrapper cannot promise it is
# untouched and will not destroy it, so it says so rather than reusing one the
# operator believes was replaced.
out_dir="$(mktemp -d)"
rc=0
STUB_KEEP_PROVIDER=yes SANDBOX_PROVIDER=digitalocean SANDBOX_DROPLET_IP=198.51.100.7 \
  run_sandbox_clean --label acct-doreset --out-dir "$out_dir" --reset || rc=$?
assert_eq "a reset of the operator's droplet is refused" "2" "$rc"
row="$(row_of "$out_dir")" || row=""
assert_eq "and reads as a run that never happened" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
assert_contains "rather than quietly reusing the droplet" "doctl" "$(jq -r .detail <<<"$row")"
rm -rf "$out_dir"

# --- Two labels on one worker -----------------------------------------------
#
# Under Lima each label gets its own VM, so the guest paths could be constants
# and nothing noticed. A droplet is shared, and spike-batch launches labels
# concurrently: with shared paths the second run clears the first's output
# directory, overwrites the runner script the first's detached job is still
# reading, and both wrappers then collect whichever exit code and ledger row
# arrived last. Two runs, one result, both recorded as successes.
#
# Read off the launch command rather than from a live pair of runs, since what
# has to differ is the paths themselves.

launch_paths_for() {
  local label="$1" argv_log
  argv_log="$(mktemp)"
  STUB_LAUNCH_ARGV="$argv_log" STUB_EXIT_CODE=0 \
    run_sandbox_clean --label "$label" --out-dir "$(mktemp -d)" >/dev/null 2>&1 || true
  cat "$argv_log"
  rm -f "$argv_log"
}

paths_one="$(launch_paths_for two-on-one-a)"
paths_two="$(launch_paths_for two-on-one-b)"

assert_contains "a run's output directory carries its label" \
  "/tmp/spike-out-two-on-one-a" "$paths_one"
assert_excludes "and not another run's" \
  "/tmp/spike-out-two-on-one-b" "$paths_one"
assert_contains "the runner script carries it too" \
  "/tmp/spike-runner-two-on-one-b.sh" "$paths_two"
assert_excludes "so a second launch cannot overwrite the first's" \
  "/tmp/spike-runner-two-on-one-a.sh" "$paths_two"

# The working tree is the worst of the three to share: a second run checking out
# its own branch would move the tree under a session that is still editing it.
runner_body="$(mktemp)"
STUB_RUNNER_STDIN="$runner_body" STUB_EXIT_CODE=0 \
  run_sandbox_clean --label two-on-one-c --out-dir "$(mktemp -d)" >/dev/null 2>&1 || true
assert_contains "each run gets its own working tree on the worker" \
  "-two-on-one-c" "$(grep '^cd ' "$runner_body")"
rm -f "$runner_body"

# --- Bringing the branch back ------------------------------------------------
#
# Every case above stubs sandbox_pull_branch, which is how a run reported
# RunFinished with exit code 0 while its work stayed on a worker that was then
# destroyed. The fetch is serialized through a lock file, and a redirection onto
# a path whose directory does not exist fails the subshell before the fetch is
# attempted -- so the branch never came back and the account said commits: null,
# truthfully and to nobody's attention.
#
# Only the Lima path created that directory, so any laptop that had ever booted
# a Lima worker had it already. A droplet does not.

# XDG_STATE_HOME is set inside the subshell on purpose: the case is about a
# machine that has never had one.
# shellcheck disable=SC2030,SC2031
pull_branch_in() {
  (
    set -euo pipefail
    export XDG_STATE_HOME="$1"
    # shellcheck source=../../../scripts/secret-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/secret-lib.sh"
    # shellcheck source=../../../scripts/droplet-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/droplet-lib.sh"
    # shellcheck source=./sandbox-lib.sh disable=SC1091
    source "$SCRIPT_DIR/sandbox-lib.sh"

    PROJECT_ROOT="$REPO_ROOT"
    PROJECT_NAME=barbarosa
    WORK_BRANCH=spike/pull-branch
    GUEST_PROJECT_DIR=/guest/project
    ACCOUNT_COMMITS=""

    # The transfer itself is not what is under test here; whether it is reached
    # is. Counting commits is stubbed the same way, since this repository has no
    # such branch.
    sandbox_guest_url() { printf 'guest:%s' "$1"; }
    sandbox_git_ssh() { return 0; }
    git() { printf '%s\n' "${STUB_COMMIT_COUNT:-3}"; }

    sandbox_pull_branch >/dev/null 2>&1
    printf '%s' "$ACCOUNT_COMMITS"
  )
}

fresh_state="$(mktemp -d)/never-used"
assert_eq "the branch comes back on a machine with no state directory yet" \
  "3" "$(pull_branch_in "$fresh_state")"
assert_eq "and the directory the lock needs is made rather than assumed" \
  "yes" "$([[ -d "$fresh_state/barbarosa" ]] && echo yes)"

# A fetch that fails leaves a row whose ending reads as a success, on a worker
# about to be destroyed. `spike-account --read` already prints "no branch
# fetched" from the null count; what was missing was why.
#
# The ending is deliberately not changed. It names what stopped the run, and the
# run was not stopped by this.
lost_branch="$(
  (
    set -euo pipefail
    XDG_STATE_HOME="$(mktemp -d)"
    export XDG_STATE_HOME
    # shellcheck source=../../../scripts/secret-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/secret-lib.sh"
    # shellcheck source=../../../scripts/droplet-lib.sh disable=SC1091
    source "$REPO_ROOT/scripts/droplet-lib.sh"
    # shellcheck source=./sandbox-lib.sh disable=SC1091
    source "$SCRIPT_DIR/sandbox-lib.sh"
    PROJECT_ROOT="$REPO_ROOT"
    PROJECT_NAME=barbarosa
    WORK_BRANCH=spike/lost
    GUEST_PROJECT_DIR=/guest/project
    ACCOUNT_WORKER=digitalocean:12345
    ACCOUNT_ENDING=RunFinished
    ACCOUNT_COMMITS=""
    ACCOUNT_DETAIL=""
    sandbox_guest_url() { printf 'guest:%s' "$1"; }
    sandbox_git_ssh() { return 1; }
    sandbox_pull_branch >/dev/null 2>&1
    printf '%s|%s|%s' "$ACCOUNT_ENDING" "${ACCOUNT_COMMITS:-unset}" "$ACCOUNT_DETAIL"
  )
)"
assert_contains "a lost branch says which worker still has the work" \
  "digitalocean:12345" "${lost_branch##*|}"
assert_eq "and leaves the commit count unset rather than zero" \
  "unset" "$(cut -d'|' -f2 <<<"$lost_branch")"
assert_eq "and does not rename the ending, which says what stopped the run" \
  "RunFinished" "$(cut -d'|' -f1 <<<"$lost_branch")"

# --- Summary ----------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$pass_count" "$fail_count"
if [[ $fail_count -gt 0 ]]; then
  printf 'failed: %s\n' "${failures[@]}" >&2
  exit 1
fi
