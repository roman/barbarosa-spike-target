#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCOUNT=(bash "$SCRIPT_DIR/spike-account.sh")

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

assert_nonzero_exit() {
  local name="$1" rc="$2"
  if [[ "$rc" -ne 0 ]]; then _pass "$name"; else _fail "$name" "non-zero exit" "exit 0"; fi
}

new_out() {
  local dir
  dir="$(mktemp -d)"
  printf '%s/account.jsonl' "$dir"
}

# --- A run that finished and left work -------------------------------------

out="$(new_out)"
"${ACCOUNT[@]}" --out "$out" --label s1-01 --ending RunFinished \
  --started-at 2026-08-09T22:00:00Z --exit-code 0 --commits 3 \
  --branch spike/s1-01 --worker barbarosa-worker-s1-01 2>/dev/null

assert_eq "finished run appends one row" "1" "$(wc -l <"$out")"
row="$(tail -1 "$out")"
assert_eq "label recorded" "s1-01" "$(jq -r .label <<<"$row")"
assert_eq "ending recorded" "RunFinished" "$(jq -r .ending <<<"$row")"
assert_eq "start time recorded" "2026-08-09T22:00:00Z" "$(jq -r .started_at <<<"$row")"
assert_eq "commits recorded" "3" "$(jq -r .commits <<<"$row")"
assert_eq "branch recorded" "spike/s1-01" "$(jq -r .branch <<<"$row")"
assert_eq "worker recorded" "barbarosa-worker-s1-01" "$(jq -r .worker <<<"$row")"

# The wrapper stamps the ending itself, so the morning can tell a run that
# stopped at midnight from one that stopped at dawn.
assert_eq "end time is stamped" "true" \
  "$(jq -r '.ended_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")' <<<"$row")"

# --- A run that produced nothing -------------------------------------------
#
# The case the account exists for. It must be distinguishable from a night that
# never started, and both must be distinguishable from a night that worked.

out="$(new_out)"
"${ACCOUNT[@]}" --out "$out" --label s1-02 --ending RunFinished \
  --started-at 2026-08-09T22:00:00Z --exit-code 0 --commits 0 2>/dev/null
row="$(tail -1 "$out")"
assert_eq "a run that committed nothing still gets a row" "RunFinished" "$(jq -r .ending <<<"$row")"
assert_eq "zero commits is recorded as zero, not as absent" "0" "$(jq -r .commits <<<"$row")"

# --- A night that never started --------------------------------------------

out="$(new_out)"
"${ACCOUNT[@]}" --out "$out" --label s1-03 --ending RunNeverStarted \
  --detail "worker VM did not boot" 2>/dev/null
row="$(tail -1 "$out")"
assert_eq "a night that never started gets a row" "RunNeverStarted" "$(jq -r .ending <<<"$row")"
assert_eq "unknown commit count is null, not zero" "null" "$(jq -r .commits <<<"$row")"
assert_eq "unknown exit code is null" "null" "$(jq -r .exit_code <<<"$row")"
assert_eq "detail recorded" "worker VM did not boot" "$(jq -r .detail <<<"$row")"

# --- A run that crashed -----------------------------------------------------

out="$(new_out)"
"${ACCOUNT[@]}" --out "$out" --label s1-04 --ending RunCrashed \
  --started-at 2026-08-09T22:00:00Z --exit-code 1 --commits 0 2>/dev/null
row="$(tail -1 "$out")"
assert_eq "a failed run gets a row" "RunCrashed" "$(jq -r .ending <<<"$row")"
assert_eq "failing exit code recorded" "1" "$(jq -r .exit_code <<<"$row")"

# --- Rows accumulate --------------------------------------------------------

out="$(new_out)"
"${ACCOUNT[@]}" --out "$out" --label s1-01 --ending RunFinished --exit-code 0 2>/dev/null
"${ACCOUNT[@]}" --out "$out" --label s1-02 --ending RunCrashed --exit-code 1 2>/dev/null
assert_eq "a second run appends rather than overwrites" "2" "$(wc -l <"$out")"

# --- The vocabulary is closed ----------------------------------------------
#
# An ending nobody agreed to reads exactly like one that was, so an unknown
# name is refused rather than written.

out="$(new_out)"
rc=0
"${ACCOUNT[@]}" --out "$out" --label s1-01 --ending RunExploded 2>/dev/null || rc=$?
assert_nonzero_exit "an unknown ending is refused" "$rc"

# Two agreed names joined are still not an ending. A membership test against the
# joined vocabulary accepts any contiguous run of it and would write this.
rc=0
"${ACCOUNT[@]}" --out "$out" --label s1-01 --ending "RunFinished RunCrashed" 2>/dev/null || rc=$?
assert_nonzero_exit "two endings at once are refused" "$rc"
assert_eq "a refused ending writes nothing" "0" "$([[ -f $out ]] && wc -l <"$out" || echo 0)"

# --- Required arguments -----------------------------------------------------

rc=0
"${ACCOUNT[@]}" --label s1-01 --ending RunFinished 2>/dev/null || rc=$?
assert_nonzero_exit "--out is required" "$rc"

out="$(new_out)"
rc=0
"${ACCOUNT[@]}" --out "$out" --ending RunFinished 2>/dev/null || rc=$?
assert_nonzero_exit "--label is required" "$rc"

out="$(new_out)"
rc=0
"${ACCOUNT[@]}" --out "$out" --label s1-01 2>/dev/null || rc=$?
assert_nonzero_exit "--ending is required" "$rc"

# --- Numbers are numbers ----------------------------------------------------

out="$(new_out)"
rc=0
"${ACCOUNT[@]}" --out "$out" --label s1-01 --ending RunFinished --exit-code yes 2>/dev/null || rc=$?
assert_nonzero_exit "a non-numeric exit code is refused" "$rc"

rc=0
"${ACCOUNT[@]}" --out "$out" --label s1-01 --ending RunFinished --commits many 2>/dev/null || rc=$?
assert_nonzero_exit "a non-numeric commit count is refused" "$rc"

rc=0
"${ACCOUNT[@]}" --out "$out" --ending RunFinished --label 2>/dev/null || rc=$?
assert_nonzero_exit "a flag with no value is refused" "$rc"

# --- A detail that spans lines ----------------------------------------------
#
# sandbox_die's refusal of an API key runs to four lines, and four lines in a
# JSONL file would be four rows saying nothing.

out="$(new_out)"
"${ACCOUNT[@]}" --out "$out" --label s1-01 --ending RunNeverStarted \
  --detail "first line
second line" 2>/dev/null
assert_eq "a multi-line detail stays one row" "1" "$(wc -l <"$out")"
assert_eq "and keeps its newline" "first line
second line" "$(jq -r .detail <"$out")"

# --- Concurrent appends -----------------------------------------------------
#
# Runs with different labels are launched together, so their wrappers finish
# together. This pins the property rather than the mechanism: rows this size
# append atomically whether or not anything locks, so it passes with the lock
# removed. What it would catch is a rewrite that reads the file and writes it
# back.

out="$(new_out)"
for i in $(seq 1 20); do
  "${ACCOUNT[@]}" --out "$out" --label "s1-$i" --ending RunFinished --commits "$i" 2>/dev/null &
done
wait
assert_eq "twenty concurrent appends leave twenty rows" "20" "$(wc -l <"$out")"
assert_eq "and every one of them parses" "20" "$(jq -s 'length' "$out" 2>/dev/null || echo 0)"

# --- Reading it back --------------------------------------------------------
#
# The morning has to be one command. Answering "did anything run, and did it
# leave anything" must not need jq, a transcript, or the ledger.

out="$(new_out)"
"${ACCOUNT[@]}" --out "$out" --label s1-01 --ending RunFinished \
  --started-at 2026-08-09T22:00:00Z --exit-code 0 --commits 3 --branch spike/s1-01 2>/dev/null
"${ACCOUNT[@]}" --out "$out" --label s1-02 --ending RunNeverStarted \
  --detail "worker VM did not boot" 2>/dev/null

read_output="$("${ACCOUNT[@]}" --read "$out")"
assert_eq "one line per run" "2" "$(wc -l <<<"$read_output")"
assert_contains "the reading names the run" "s1-01" "$read_output"
assert_contains "the reading names the ending" "RunFinished" "$read_output"
assert_contains "the reading says what came back" "3 commits" "$read_output"
assert_contains "the reading carries the detail" "worker VM did not boot" "$read_output"

rc=0
"${ACCOUNT[@]}" --read "$(mktemp -u)" >/dev/null 2>&1 || rc=$?
assert_nonzero_exit "reading a missing account fails" "$rc"

# --- Summary ----------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$pass_count" "$fail_count"
if [[ $fail_count -gt 0 ]]; then
  printf 'failed: %s\n' "${failures[@]}" >&2
  exit 1
fi
