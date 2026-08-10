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
    # shellcheck source=./sandbox-lib.sh disable=SC1091
    source "$SCRIPT_DIR/sandbox-lib.sh"
    cd "${SANDBOX_TEST_REPO:-$REPO_ROOT}"

    # Every stub below is called by the sourced library rather than from this
    # file, and ACCOUNT_COMMITS is read by its exit handler.
    sandbox_build_image() { :; }
    sandbox_start_vm() { :; }
    sandbox_pull_capture() { return "${STUB_CAPTURE_RC:-0}"; }
    sandbox_pull_branch() { ACCOUNT_COMMITS="${STUB_COMMITS:-0}"; }
    sandbox_seed_project() { return "${STUB_SEED_RC:-0}"; }

    # The only collaborator stubbed on the paths under test, so the launch and
    # the wait loop are the real ones — including where they stamp the start
    # time and set the ending. Stubbing those two functions instead would leave
    # the suite asserting against its own copy of the behaviour.
    #
    # Calls are told apart by content rather than by call order, which survives
    # the wrapper being reordered: `setsid` appears only in the launch, and
    # `.exit_code` only in the wait.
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
          [[ -z ${STUB_LAUNCH_STDIN:-} ]] || cat >"$STUB_LAUNCH_STDIN"
          [[ -z ${STUB_LAUNCH_ARGV:-} ]] || printf '%s\n' "$*" >"$STUB_LAUNCH_ARGV"
          return "${STUB_LAUNCH_RC:-0}"
          ;;
        *spike-runner*) return "${STUB_RUNNER_WRITE_RC:-0}" ;;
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

# --- A night that never started --------------------------------------------
#
# The preflight refuses before any VM is built, so nothing here touches Lima.
# What matters is that refusing still produces a row: the morning has to be able
# to tell this from a night that ran and did nothing.

out_dir="$(mktemp -d)"
rc=0
run_sandbox --label acct-test-01 --task-file "$out_dir/no-such-task.md" \
  --model sonnet --permission-mode bypassPermissions \
  --max-budget-usd 1 --out-dir "$out_dir" || rc=$?

assert_eq "a refused run still exits non-zero" "2" "$rc"
account="$out_dir/account.jsonl"

if [[ -f $account ]]; then
  _pass "a night that never started leaves an account row"
  row="$(tail -1 "$account")"
  assert_eq "the ending says no run happened" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
  assert_eq "the label is recorded" "acct-test-01" "$(jq -r .label <<<"$row")"
  assert_eq "no start time is claimed" "null" "$(jq -r .started_at <<<"$row")"
  assert_eq "no commit count is claimed" "null" "$(jq -r .commits <<<"$row")"
  assert_contains "the reason is carried" "task file not found" "$(jq -r .detail <<<"$row")"
  assert_contains "the branch it would have used is named" "spike/acct-test-01" "$(jq -r .branch <<<"$row")"
else
  _fail "a night that never started leaves an account row" "$account exists" "missing"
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

# --- A token that expired overnight ----------------------------------------
#
# The likeliest way for an unattended night to produce no run at all, and the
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

# --- Warming is not a night -------------------------------------------------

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

# --- Summary ----------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$pass_count" "$fail_count"
if [[ $fail_count -gt 0 ]]; then
  printf 'failed: %s\n' "${failures[@]}" >&2
  exit 1
fi
