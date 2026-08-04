#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPIKE_AUDIT="$SCRIPT_DIR/spike-audit.sh"

# Unique canary: fixed prefix + this suite's PID. Cannot collide with anything
# already on the machine.
CANARY="SPIKE-AUDIT-CANARY-$$"

# Every case scopes the audit's disk search to this directory. The default
# roots include /home, which on a developer laptop takes about seventy seconds
# per invocation and turned this suite into a ten-minute run. The process and
# environment scans are unaffected by the narrowing, and the disk case plants
# its canary in here.
AUDIT_ROOT="$(mktemp -d)"

pass_count=0
fail_count=0
declare -a failures=()

# Global registries for the EXIT trap so background processes and temp files
# are cleaned up even if a test exits the suite early.
declare -a _bg_pids=()
declare -a _tmp_files=()

_atexit() {
  local pid f
  if [[ ${#_bg_pids[@]} -gt 0 ]]; then
    for pid in "${_bg_pids[@]}"; do
      kill "$pid" 2>/dev/null || true
    done
  fi
  if [[ ${#_tmp_files[@]} -gt 0 ]]; then
    for f in "${_tmp_files[@]}"; do
      rm -f "$f"
    done
  fi
  [[ -z ${AUDIT_ROOT:-} ]] || rm -rf "$AUDIT_ROOT"
}
trap _atexit EXIT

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

assert_nonzero_exit() {
  local name="$1" rc="$2"
  if [[ "$rc" -ne 0 ]]; then _pass "$name"; else _fail "$name" "non-zero exit" "exit 0"; fi
}

assert_contains() {
  local name="$1" needle="$2" haystack="$3"
  if [[ "$haystack" == *"$needle"* ]]; then _pass "$name"; else _fail "$name" "*$needle*" "$haystack"; fi
}

assert_not_contains() {
  local name="$1" needle="$2" haystack="$3"
  if [[ "$haystack" != *"$needle"* ]]; then _pass "$name"; else _fail "$name" "no '$needle'" "$haystack"; fi
}

test_argv_canary_is_counted_and_command_is_named() {
  # A bash process in a loop has the canary as a positional argument. The loop
  # prevents bash from exec-optimising the last command and replacing its own
  # process image, which would drop the canary from /proc/PID/cmdline.
  bash -c 'while :; do sleep 1; done' _ "$CANARY" &
  local argv_pid=$!
  _bg_pids+=("$argv_pid")

  local out rc=0
  out=$(printf '%s\n' "$CANARY" | bash "$SPIKE_AUDIT" "$AUDIT_ROOT") || rc=$?

  kill "$argv_pid" 2>/dev/null || true
  wait "$argv_pid" 2>/dev/null || true

  assert_eq "argv canary: exits zero" "0" "$rc"
  assert_eq "argv canary: argv_hits is one" "1" \
    "$(jq -r '.argv_hits' <<< "$out")"
  # argv_processes must name the command, not reproduce the secret argument.
  assert_not_contains "argv canary: argv_processes omits the secret" "$CANARY" \
    "$(jq -r '.argv_processes | join(" ")' <<< "$out")"
}

test_environ_canary_is_counted() {
  # A long-running process with the canary injected into its environment via a
  # named variable. sleep does not put the canary in its own argv.
  SPIKE_AUDIT_TEST_TOKEN="$CANARY" sleep infinity &
  local env_pid=$!
  _bg_pids+=("$env_pid")

  local out rc=0
  out=$(printf '%s\n' "$CANARY" | bash "$SPIKE_AUDIT" "$AUDIT_ROOT") || rc=$?

  kill "$env_pid" 2>/dev/null || true
  wait "$env_pid" 2>/dev/null || true

  assert_eq "environ canary: exits zero" "0" "$rc"
  assert_eq "environ canary: environ_hits is one" "1" \
    "$(jq -r '.environ_hits' <<< "$out")"
}

test_disk_canary_is_counted_with_path() {
  local disk_file="$AUDIT_ROOT/spike-audit-test-$$"
  printf '%s\n' "$CANARY" >"$disk_file"
  _tmp_files+=("$disk_file")

  local out rc=0
  out=$(printf '%s\n' "$CANARY" | bash "$SPIKE_AUDIT" "$AUDIT_ROOT") || rc=$?

  rm -f "$disk_file"

  assert_eq "disk canary: exits zero" "0" "$rc"
  assert_eq "disk canary: disk_hits is one" "1" \
    "$(jq -r '.disk_hits' <<< "$out")"
  assert_contains "disk canary: disk_paths names the file" "$disk_file" \
    "$(jq -r '.disk_paths | join("\n")' <<< "$out")"
}

test_absent_canary_reports_all_zeros() {
  # A canary that was never planted anywhere; all three counts must be zero and
  # the exit must be clean.
  local absent="SPIKE-AUDIT-ABSENT-$$"
  local out rc=0
  out=$(printf '%s\n' "$absent" | bash "$SPIKE_AUDIT" "$AUDIT_ROOT") || rc=$?

  assert_eq "absent canary: exits zero" "0" "$rc"
  assert_eq "absent canary: argv_hits is zero" "0" \
    "$(jq -r '.argv_hits' <<< "$out")"
  assert_eq "absent canary: environ_hits is zero" "0" \
    "$(jq -r '.environ_hits' <<< "$out")"
  assert_eq "absent canary: disk_hits is zero" "0" \
    "$(jq -r '.disk_hits' <<< "$out")"
}

test_empty_stdin_exits_nonzero_with_message() {
  local rc=0 err
  err=$(printf '' | bash "$SPIKE_AUDIT" "$AUDIT_ROOT" 2>&1 >/dev/null) || rc=$?

  assert_nonzero_exit "empty stdin: exits non-zero" "$rc"
  assert_contains "empty stdin: message on stderr" "no token" "$err"
}

test_no_stderr_on_normal_run() {
  # /proc/PID/environ can pass a readability test and still refuse to open due
  # to the ptrace access check; the first version of this script let that
  # failure reach stderr on every invocation.
  local absent="SPIKE-AUDIT-ABSENT-$$"
  local rc=0 err
  err=$(printf '%s\n' "$absent" | bash "$SPIKE_AUDIT" "$AUDIT_ROOT" 2>&1 >/dev/null) || rc=$?

  assert_eq "no stderr: nothing on stderr during a normal run" "" "$err"
}

test_argv_canary_is_counted_and_command_is_named
test_environ_canary_is_counted
test_disk_canary_is_counted_with_path
test_absent_canary_reports_all_zeros
test_empty_stdin_exits_nonzero_with_message
test_no_stderr_on_normal_run

printf '\n%d passed, %d failed\n' "$pass_count" "$fail_count"
if [[ $fail_count -gt 0 ]]; then
  printf 'failed: %s\n' "${failures[@]}" >&2
  exit 1
fi
