#!/usr/bin/env bash
#
# Covers the droplet primitives on their own, against a doctl that reaches
# DigitalOcean in none of them.
#
# The wrapper's suite already drives these through a whole run, which is where
# the policy around them is checked. What it cannot show is a primitive
# behaving differently for its second caller: the dispatcher reuses a droplet
# where the wrapper refuses one, so each has to be correct on its own terms
# rather than correct in the one arrangement that has been exercised.
#
# The doctl stubs are called by the sourced library rather than from this file,
# which shellcheck cannot see from here.
# shellcheck disable=SC2329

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

# shellcheck source=./droplet-lib.sh disable=SC1091
source "$SCRIPT_DIR/droplet-lib.sh"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# --- droplet_find ------------------------------------------------------------
#
# The listing doctl prints, in the order droplet_find asks for the columns.
doctl() {
  printf '%s\n' "$*" >>"${DOCTL_LOG:-/dev/null}"
  [[ -z ${DOCTL_RC:-} ]] || return "$DOCTL_RC"
  printf '%s\n' "${DOCTL_LISTING-}"
}

DOCTL_LISTING=$'12345    barbarosa-worker-s1-01    198.51.100.9\n67890    barbarosa-orchestrator    203.0.113.4'

assert_eq "a droplet is found by name under its tag" \
  "67890 203.0.113.4" \
  "$(droplet_find barbarosa-orchestrator barbarosa-orchestrator)"

assert_eq "and a name nothing answers to finds nothing" \
  "" \
  "$(droplet_find barbarosa-orchestrator barbarosa-worker-absent)"

# A caller cannot conclude there is no droplet from a listing that did not
# happen. Both the wrapper and the dispatcher create when this prints nothing,
# so a failure read as an empty answer creates a second machine beside a
# billing one.
find_rc=0
DOCTL_RC=1 droplet_find barbarosa-orchestrator barbarosa-orchestrator >/dev/null || find_rc=$?
assert_eq "a listing that failed is not an empty listing" "1" "$find_rc"

DOCTL_LOG="$WORK_DIR/doctl.log"
droplet_find some-tag some-name >/dev/null
assert_contains "the search is narrowed to the tag it was given" \
  "--tag-name some-tag" "$(cat "$DOCTL_LOG")"
unset DOCTL_LOG

# --- droplet_write_host_key --------------------------------------------------

key_dir="$WORK_DIR/keys"
mkdir -p "$key_dir"
droplet_write_host_key "$key_dir" barbarosa-orchestrator

assert_eq "a host key is generated for the droplet" \
  "yes" "$([[ -s $key_dir/host_key ]] && echo yes)"

assert_contains "and it is the ed25519 the image serves" \
  "ssh-ed25519" "$(cat "$key_dir/host_key.pub")"

# Read back through jq rather than compared as text, because the guest reads it
# with jq: a key that survives the round trip is the only shape that matters.
assert_eq "the user-data carries the private half verbatim" \
  "$(cat "$key_dir/host_key")" \
  "$(jq -r '.ssh_host_ed25519_key' "$key_dir/user-data.json")"

# The public half is what the creator pins. Sending it would tell the droplet
# what it already derives, and every field in user-data is readable without
# privilege by anything on the machine.
assert_eq "and nothing else" \
  "ssh_host_ed25519_key" \
  "$(jq -r 'keys | join(",")' "$key_dir/user-data.json")"

# Which makes the user-data as much a secret as the key file itself. A
# redirection creates its target at the ambient umask, and on most machines
# that is world-readable.
assert_eq "the user-data is no more readable than the key inside it" \
  "600" "$(stat -c %a "$key_dir/user-data.json")"
assert_eq "as ssh-keygen already ensures for the key" \
  "600" "$(stat -c %a "$key_dir/host_key")"

# --- droplet_pin_host_key ----------------------------------------------------

declare -a ssh_options=()
droplet_pin_host_key "$key_dir" 203.0.113.4 ssh_options

assert_contains "a pinned connection refuses an unknown key" \
  "StrictHostKeyChecking=yes" "${ssh_options[*]}"

assert_contains "and accepts one algorithm, because the image serves one key" \
  "HostKeyAlgorithms=ssh-ed25519" "${ssh_options[*]}"

# A pin that also accepts whatever is in /etc/ssh/ssh_known_hosts is not a pin.
assert_contains "and consults no known_hosts but this droplet's" \
  "GlobalKnownHostsFile=/dev/null" "${ssh_options[*]}"

assert_contains "the known_hosts is written for this droplet alone" \
  "UserKnownHostsFile=$key_dir/known_hosts" "${ssh_options[*]}"

assert_eq "and names the address against the key the creator chose" \
  "203.0.113.4 $(cat "$key_dir/host_key.pub")" \
  "$(cat "$key_dir/known_hosts")"

# --- droplet_await_answer ----------------------------------------------------

probe_attempts=0
probe_succeeds_on() {
  probe_attempts=$((probe_attempts + 1))
  [[ $probe_attempts -ge $1 ]]
}

probe_attempts=0
await_rc=0
droplet_await_answer "a droplet that is already up" 5 1 probe_succeeds_on 1 >/dev/null || await_rc=$?
assert_eq "a droplet that answers at once is not waited for" "0" "$await_rc"
assert_eq "and is probed once" "1" "$probe_attempts"

probe_attempts=0
await_rc=0
droplet_await_answer "a droplet that answers late" 5 1 probe_succeeds_on 3 >/dev/null || await_rc=$?
assert_eq "a droplet that answers late is waited for" "0" "$await_rc"

# Expiring returns rather than dying, because what a droplet that never
# answered means differs by caller: the wrapper has a run to account for and
# the dispatcher has a machine to destroy.
probe_attempts=0
await_rc=0
droplet_await_answer "a droplet that never answers" 0 1 false >/dev/null 2>&1 || await_rc=$?
assert_eq "a droplet that never answers gives up" "1" "$await_rc"

# The polling attempts are silenced, and the last one is not: why a droplet
# never answered is in ssh's message and nowhere else.
await_stderr="$(droplet_await_answer "a droplet that never answers" 0 1 \
  bash -c 'echo "connection refused" >&2; exit 1' 2>&1 >/dev/null || true)"
assert_contains "and shows the attempt that says why" \
  "connection refused" "$await_stderr"

# --- droplet_await_gone ------------------------------------------------------

DOCTL_LISTING=$'12345    barbarosa-orchestrator    203.0.113.4'
# Counted in a file rather than a variable. droplet_find reads the listing
# through a command substitution, so a stub counting in a variable counts in a
# subshell and every call looks like the first.
gone_calls="$WORK_DIR/gone.calls"
doctl() {
  printf 'x' >>"$gone_calls"
  [[ -z ${DOCTL_RC:-} ]] || return "$DOCTL_RC"
  # Stops listing the droplet once the caller has asked as many times as the
  # case says it takes.
  [[ "$(wc -c <"$gone_calls")" -lt ${GONE_AFTER:-1} ]] || return 0
  printf '%s\n' "$DOCTL_LISTING"
}

: >"$gone_calls"
gone_rc=0
GONE_AFTER=2 droplet_await_gone barbarosa-orchestrator barbarosa-orchestrator 12345 10 || gone_rc=$?
assert_eq "a destroyed droplet stops being listed" "0" "$gone_rc"

: >"$gone_calls"
gone_rc=0
GONE_AFTER=99 droplet_await_gone barbarosa-orchestrator barbarosa-orchestrator 12345 0 || gone_rc=$?
assert_eq "one that keeps being listed gives up" "1" "$gone_rc"

# Told apart from the timeout, because they send an operator to different
# places: one is DigitalOcean being slow and the other is doctl not working.
: >"$gone_calls"
gone_rc=0
DOCTL_RC=1 droplet_await_gone barbarosa-orchestrator barbarosa-orchestrator 12345 10 || gone_rc=$?
assert_eq "and a listing that failed is told apart from either" "2" "$gone_rc"

# A droplet answering to the name that is not the one destroyed is a different
# machine. Whether to create beside it is the caller's decision.
: >"$gone_calls"
gone_rc=0
GONE_AFTER=99 droplet_await_gone barbarosa-orchestrator barbarosa-orchestrator 54321 10 || gone_rc=$?
assert_eq "a different droplet under the name is not the one waited for" "0" "$gone_rc"

printf '\n%d passed, %d failed\n' "$pass_count" "$fail_count"
if [[ $fail_count -gt 0 ]]; then
  printf 'failed: %s\n' "${failures[@]}" >&2
  exit 1
fi
