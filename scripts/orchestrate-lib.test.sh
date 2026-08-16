#!/usr/bin/env bash
#
# Covers the decisions the orchestrator makes, against a git remote that is
# another directory and a DigitalOcean that is a shell function.
#
# Two carry most of the weight. The id this machine deletes has to come back
# from the metadata service as a number, because a machine deleting by an id it
# was told wrongly deletes a different machine on the same account. And the
# token that does the deleting must not reach a command line, because anything
# else on the droplet can read one and it creates and bills droplets without
# limit.
#
# The stubs are called by the sourced library rather than from this file, and
# the variables set here are read by it.
# shellcheck disable=SC2329,SC2034

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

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

# shellcheck source=./orchestrate-lib.sh disable=SC1091
source "$SCRIPT_DIR/orchestrate-lib.sh"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# --- Which droplet this is ---------------------------------------------------

metadata_body=""
metadata_rc=0
curl_argv="$WORK_DIR/curl.argv"
curl_stdin="$WORK_DIR/curl.stdin"
: >"$curl_argv"
: >"$curl_stdin"
curl() {
  printf '%s\n' "$*" >>"$curl_argv"
  # Drained whether or not a case reads it: orchestrate_api pipes a config in,
  # and a stub that returns without reading races printf into SIGPIPE.
  if [[ $* == *-K* ]]; then
    cat >>"$curl_stdin"
  fi
  [[ $metadata_rc -eq 0 ]] || return "$metadata_rc"
  printf '%s' "$metadata_body"
}

metadata_body=592838139
assert_eq "the droplet id comes back from the metadata service" \
  "592838139" "$(orchestrate_own_id)"

# Anything that is not a number is not a droplet id. A machine that deleted by
# whatever answered would be deleting some other droplet on the account.
metadata_body="<html>gateway timeout</html>"
own_rc=0
orchestrate_own_id >/dev/null || own_rc=$?
assert_eq "an answer that is not a number is not an id" "1" "$own_rc"

metadata_body=""
own_rc=0
orchestrate_own_id >/dev/null || own_rc=$?
assert_eq "and neither is an empty answer" "1" "$own_rc"

metadata_body=592838139
metadata_rc=7
own_rc=0
orchestrate_own_id >/dev/null || own_rc=$?
assert_eq "a metadata service that cannot be reached is not an id either" "1" "$own_rc"
metadata_rc=0

# --- How the token reaches DigitalOcean --------------------------------------

: >"$curl_argv"
: >"$curl_stdin"
metadata_body=204
DIGITALOCEAN_ACCESS_TOKEN="dop_v1_MUSTNOTREACHARGV"
orchestrate_api DELETE "droplets/592838139" >/dev/null

# The exposure spike-audit exists to catch on a worker, and no better here: a
# command line is readable by anything else on the machine, and this token
# creates and bills droplets without limit.
assert_excludes "the DigitalOcean token does not reach a command line" \
  "dop_v1_MUSTNOTREACHARGV" "$(cat "$curl_argv")"
assert_contains "it is read from a config on stdin instead" \
  "dop_v1_MUSTNOTREACHARGV" "$(cat "$curl_stdin")"
assert_contains "as an Authorization header" \
  'header = "Authorization: Bearer' "$(cat "$curl_stdin")"
assert_contains "and the request names the droplet" "droplets/592838139" "$(cat "$curl_argv")"

# --- Where the three secrets come from ---------------------------------------
#
# The environment, not this process's stdin. A background job in a
# non-interactive shell has its stdin redirected from /dev/null before any
# explicit redirection, so a detached orchestrator reading stdin gets EOF and
# dies before it does anything -- silently, because a `read` that fails under
# errexit says nothing at all. That is what the first version of this did, and
# a droplet is what found it.

check_secrets_in() {
  (
    set -euo pipefail
    PUSH_TOKEN=""
    orchestrate_check_secrets
    printf 'claude=[%s] do=[%s] push=[%s]\n' \
      "$CLAUDE_CODE_OAUTH_TOKEN" "$DIGITALOCEAN_ACCESS_TOKEN" "$PUSH_TOKEN"
  )
}

assert_eq "the three secrets are taken from the environment" \
  "claude=[sk-ant-oat-x] do=[dop_v1_y] push=[ghs_z]" \
  "$(CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat-x DIGITALOCEAN_ACCESS_TOKEN=dop_v1_y \
    BARBAROSA_PUSH_TOKEN=ghs_z check_secrets_in)"

# A dispatch without a push credential says so and runs anyway, so an absent one
# is ordinary rather than a fault.
assert_eq "an absent push credential is not fatal" \
  "claude=[sk-ant-oat-x] do=[dop_v1_y] push=[]" \
  "$(CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat-x DIGITALOCEAN_ACCESS_TOKEN=dop_v1_y \
    BARBAROSA_PUSH_TOKEN='' check_secrets_in)"

# Without this one the machine can neither make a worker nor delete itself, so
# it would boot, do nothing, and bill.
secrets_rc=0
secrets_msg="$(CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat-x DIGITALOCEAN_ACCESS_TOKEN='' \
  check_secrets_in 2>&1)" || secrets_rc=$?
assert_eq "no DigitalOcean token is fatal before anything is created" "2" "$secrets_rc"
assert_contains "and the reason names what the machine could not have done" \
  "delete itself" "$secrets_msg"

# It must say which one is missing rather than exiting empty-handed: an
# orchestrator that dies without a word leaves the dispatch to time out and
# report only that the job never started.
secrets_rc=0
secrets_msg="$(CLAUDE_CODE_OAUTH_TOKEN='' DIGITALOCEAN_ACCESS_TOKEN=dop_v1_y \
  check_secrets_in 2>&1)" || secrets_rc=$?
assert_eq "no subscription token is fatal too" "2" "$secrets_rc"
assert_contains "and it is named" "CLAUDE_CODE_OAUTH_TOKEN" "$secrets_msg"

# --- The evidence, pushed --------------------------------------------------

REPO_DIR="$WORK_DIR/repo"
TARGET_REPO="$WORK_DIR/target.git"
OUT_DIR="$WORK_DIR/out"
LABEL=s1-01
PUSH_TOKEN=ghs_stub
mkdir -p "$OUT_DIR"
git init -q --bare "$TARGET_REPO"
git init -q -b base "$REPO_DIR"
git -C "$REPO_DIR" config user.name tester
git -C "$REPO_DIR" config user.email tester@example.com
echo seed >"$REPO_DIR/seed"
git -C "$REPO_DIR" add seed
git -C "$REPO_DIR" -c commit.gpgsign=false commit -qm seed
git -C "$REPO_DIR" branch "spike/$LABEL"

printf '{"label":"s1-01","ending":"RunFinished"}\n' >"$OUT_DIR/account.jsonl"

push_rc=0
orchestrate_push_evidence >/dev/null 2>&1 || push_rc=$?
assert_eq "the evidence reaches the target repository" "0" "$push_rc"

# Both land under barbarosa/, which is the namespace the ruleset covers.
assert_eq "the work and the account land beside each other" \
  "refs/heads/barbarosa/account/s1-01
refs/heads/barbarosa/work/s1-01" \
  "$(git -C "$TARGET_REPO" for-each-ref --format='%(refname)' 'refs/heads/barbarosa/**')"

assert_eq "the account carries the row the harness wrote" \
  '{"label":"s1-01","ending":"RunFinished"}' \
  "$(git -C "$TARGET_REPO" show 'barbarosa/account/s1-01:account.jsonl')"

# Built with plumbing, so a reader asking what happened does not have to find
# the row among a session's own commits.
assert_eq "the account commit carries nothing but the account" \
  "account.jsonl" "$(git -C "$TARGET_REPO" ls-tree --name-only barbarosa/account/s1-01)"
assert_eq "and no history behind it" \
  "" "$(git -C "$TARGET_REPO" log --format='%P' -1 barbarosa/account/s1-01)"
assert_eq "and the working tree is untouched" \
  "" "$(git -C "$REPO_DIR" status --porcelain)"

# A run that crashed before it reached a worker still has a row, and that row is
# the whole of what release one asks for. Its absence is a defect, not a no-op.
rm -f "$OUT_DIR/account.jsonl"
push_rc=0
missing_msg="$(orchestrate_push_account 2>&1 >/dev/null)" || push_rc=$?
assert_eq "an account that is missing is a failure" "1" "$push_rc"
assert_contains "and says so" "no account row" "$missing_msg"

# A branch is the session's to write or not. Nothing was lost when there is
# none, so it is reported rather than treated as a failure of transport.
printf '{"label":"s1-02"}\n' >"$OUT_DIR/account.jsonl"
LABEL=s1-02
push_rc=0
no_branch_msg="$(orchestrate_push_evidence 2>&1 >/dev/null)" || push_rc=$?
assert_eq "a run that committed nothing still delivers its account" "0" "$push_rc"
assert_contains "and says the branch was never there" "left no branch" "$no_branch_msg"

PUSH_TOKEN=""
push_rc=0
no_token_msg="$(orchestrate_push_evidence 2>&1 >/dev/null)" || push_rc=$?
assert_eq "a job with no credential cannot deliver its evidence" "1" "$push_rc"
assert_contains "and the message says the result dies with the droplet" \
  "die with it" "$no_token_msg"

# --- Retiring ----------------------------------------------------------------

api_calls="$WORK_DIR/api.calls"
api_code=204
orchestrate_api() {
  printf '%s %s\n' "$1" "$2" >>"$api_calls"
  printf '%s' "$api_code"
}
sleep() { :; }

DIGITALOCEAN_ACCESS_TOKEN=dop_v1_stub
ORCHESTRATE_SSH_KEY_ID=98765

# Every case runs in a subshell, because every path out of orchestrate_retire
# ends in orchestrate_die. On a droplet that is correct: DigitalOcean accepts
# the delete and the machine takes the process with it, so anything this
# function reaches afterwards means the machine is still here. In a suite it
# means the exit code says nothing, and what it asked DigitalOcean says
# everything.
metadata_body=592838139
retire_msg="$( (orchestrate_retire 2>&1) || true)"

# The key opens every worker this orchestrator made, and it is registered
# against the account rather than against a droplet, so nothing else would ever
# take it away.
assert_eq "the worker key goes before the machine that could still delete it" \
  "DELETE account/keys/98765
DELETE droplets/592838139" "$(cat "$api_calls")"
assert_contains "and a machine still alive afterwards says so" \
  "still here" "$retire_msg"

# A droplet that was not deleted is a bill, so a refusal has to be loud rather
# than a return value nobody reads.
: >"$api_calls"
api_code=500
retire_msg="$( (orchestrate_retire 2>&1) || true)"
assert_contains "a delete DigitalOcean refused says the droplet is still billing" \
  "running and billing" "$retire_msg"
assert_contains "and names the answer it got" "answered 500" "$retire_msg"

# A machine that cannot establish which droplet it is must not guess: the token
# it holds reaches every droplet on the account.
: >"$api_calls"
api_code=204
metadata_body="not-an-id"
retire_msg="$( (orchestrate_retire 2>&1) || true)"
assert_excludes "a machine that cannot identify itself deletes nothing" \
  "droplets/" "$(cat "$api_calls")"
assert_excludes "and takes no key off the account either" \
  "account/keys" "$(cat "$api_calls")"
assert_contains "but says it is still running" "running and billing" "$retire_msg"

printf '\n%d passed, %d failed\n' "$pass_count" "$fail_count"
if [[ $fail_count -gt 0 ]]; then
  printf 'failed: %s\n' "${failures[@]}" >&2
  exit 1
fi
