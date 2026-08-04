#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPIKE_SETTLE="$SCRIPT_DIR/spike-settle.sh"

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

# Stands in for spike-window. Emits a snapshot whose utilization climbs by one
# point per call, which is what a settling window looks like, and lets a test
# tell the rows apart.
install_climbing_window() {
  local bin_dir="$1"
  mkdir -p "$bin_dir"
  cat >"$bin_dir/window" <<'EOF'
#!/usr/bin/env bash
counter_file="${STUB_COUNTER:?}"
n=$(cat "$counter_file" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" >"$counter_file"
jq -n -c --argjson n "$n" '{
  polled_at: "2026-08-04T0\($n):00:00Z",
  token_source: "credentials",
  error: null,
  five_hour: {utilization: (10 + $n), resets_at: "2026-08-04T05:39:59.9Z"},
  seven_day: {utilization: (40 + $n), resets_at: "2026-08-04T22:59:59.9Z"},
  raw: {five_hour: {utilization: (10 + $n)}, kept: "verbatim"}
}'
EOF
  chmod +x "$bin_dir/window"
}

# Stands in for a spike-window that cannot read the endpoint: a snapshot with
# `error` set, printed alongside a non-zero exit. This is the 401 that ran
# unnoticed for five minutes.
install_failing_window() {
  local bin_dir="$1"
  mkdir -p "$bin_dir"
  cat >"$bin_dir/window" <<'EOF'
#!/usr/bin/env bash
jq -n -c '{
  polled_at: "2026-08-04T03:00:00Z",
  token_source: "credentials",
  error: "HTTP 401",
  five_hour: null,
  seven_day: null,
  raw: {}
}'
echo "spike-window: HTTP 401" >&2
exit 1
EOF
  chmod +x "$bin_dir/window"
}

run_settle() {
  local tmp="$1"
  shift
  SPIKE_WINDOW="$tmp/bin/window" STUB_COUNTER="$tmp/counter" \
    bash "$SPIKE_SETTLE" "$@"
}

test_one_row_per_poll() {
  local tmp
  tmp=$(mktemp -d)
  install_climbing_window "$tmp/bin"

  local rc=0
  run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 2 \
    >"$tmp/out" 2>"$tmp/err" || rc=$?

  assert_eq "one row per poll: exits zero" "0" "$rc"
  # t=0, t=1, t=2 — the first poll is immediate, so a duration spans one more
  # poll than it does intervals.
  assert_eq "one row per poll: three rows over two seconds" "3" \
    "$(wc -l <"$tmp/probe.jsonl")"
  assert_eq "one row per poll: rows are distinct readings" "11 12 13" \
    "$(jq -r '.five_hour.utilization' "$tmp/probe.jsonl" | tr '\n' ' ' | sed 's/ $//')"

  rm -rf "$tmp"
}

test_snapshot_kept_verbatim() {
  local tmp
  tmp=$(mktemp -d)
  install_climbing_window "$tmp/bin"

  run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 0 \
    >/dev/null 2>&1 || true

  assert_eq "verbatim: every row is one JSON object" "1" \
    "$(jq -s 'map(select(type == "object")) | length' "$tmp/probe.jsonl")"
  assert_eq "verbatim: raw survives into the row" "verbatim" \
    "$(jq -r '.raw.kept' "$tmp/probe.jsonl")"
  assert_eq "verbatim: token_source survives into the row" "credentials" \
    "$(jq -r '.token_source' "$tmp/probe.jsonl")"

  rm -rf "$tmp"
}

test_failed_poll_is_recorded_and_reported() {
  local tmp
  tmp=$(mktemp -d)
  install_failing_window "$tmp/bin"

  local rc=0
  run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 1 \
    >"$tmp/out" 2>"$tmp/err" || rc=$?

  assert_nonzero_exit "failed poll: exits non-zero" "$rc"
  assert_eq "failed poll: the failed reading is still recorded" "2" \
    "$(wc -l <"$tmp/probe.jsonl")"
  assert_eq "failed poll: the reason is kept in the row" "HTTP 401" \
    "$(jq -r -s '.[0].error' "$tmp/probe.jsonl")"
  # The whole point of the last commit: a column of nulls has to explain itself
  # where the operator is looking.
  assert_contains "failed poll: says how many polls failed" "2 of 2" \
    "$(cat "$tmp/err")"

  rm -rf "$tmp"
}

test_refuses_an_existing_probe_file() {
  local tmp
  tmp=$(mktemp -d)
  install_climbing_window "$tmp/bin"

  echo '{"prior": true}' >"$tmp/probe.jsonl"
  local rc=0 err
  err=$(run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 0 \
    2>&1 >/dev/null) || rc=$?

  # Two probes at two cadences in one file read as one series at neither, and
  # nothing in a row records the interval that would give it away.
  assert_eq "existing probe: exits 2" "2" "$rc"
  assert_contains "existing probe: names the file" "probe.jsonl" "$err"
  assert_eq "existing probe: leaves it alone" "1" "$(wc -l <"$tmp/probe.jsonl")"

  rm -rf "$tmp"
}

test_keeps_the_reason_a_poller_that_emitted_nothing_gave() {
  local tmp
  tmp=$(mktemp -d)
  mkdir -p "$tmp/bin"
  # spike-window's `die` path: a diagnosis on stderr, nothing on stdout. This
  # is what every misconfiguration looks like — no token, no curl, a poller
  # path that resolves to nothing.
  cat >"$tmp/bin/window" <<'EOF'
#!/usr/bin/env bash
echo "spike-window: no OAuth token: set CLAUDE_CODE_OAUTH_TOKEN" >&2
exit 2
EOF
  chmod +x "$tmp/bin/window"

  local rc=0
  run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 0 \
    >/dev/null 2>"$tmp/err" || rc=$?

  assert_nonzero_exit "silent poller: exits non-zero" "$rc"
  assert_contains "silent poller: the reason reaches the row" "no OAuth token" \
    "$(jq -r -s '.[0].error' "$tmp/probe.jsonl")"
  assert_contains "silent poller: the reason reaches stderr" "no OAuth token" \
    "$(cat "$tmp/err")"

  rm -rf "$tmp"
}

test_says_so_when_a_silent_poller_gave_no_reason_either() {
  local tmp
  tmp=$(mktemp -d)
  mkdir -p "$tmp/bin"
  printf '#!/usr/bin/env bash\nexit 3\n' >"$tmp/bin/window"
  chmod +x "$tmp/bin/window"

  run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 0 \
    >/dev/null 2>&1 || true

  assert_contains "silent and mute poller: the row still explains itself" \
    "gave no reason" "$(jq -r -s '.[0].error' "$tmp/probe.jsonl")"

  rm -rf "$tmp"
}

test_progress_goes_to_stderr_not_the_file() {
  local tmp
  tmp=$(mktemp -d)
  install_climbing_window "$tmp/bin"

  run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 1 \
    >"$tmp/out" 2>"$tmp/err" || true

  assert_contains "progress: utilization is echoed while polling" "11" \
    "$(cat "$tmp/err")"
  # The file is the measurement and stdout is empty, so a caller can redirect
  # the probe into a pipeline without the progress lines contaminating it.
  assert_eq "progress: stdout stays empty" "" "$(cat "$tmp/out")"

  rm -rf "$tmp"
}

test_rejects_a_missing_out_path() {
  local tmp
  tmp=$(mktemp -d)
  install_climbing_window "$tmp/bin"

  local rc=0 err
  err=$(run_settle "$tmp" --interval 1 --duration 1 2>&1 >/dev/null) || rc=$?

  assert_eq "missing --out: exits 2" "2" "$rc"
  assert_contains "missing --out: names the argument" "--out" "$err"

  rm -rf "$tmp"
}

test_rejects_a_directory_that_does_not_exist() {
  local tmp
  tmp=$(mktemp -d)
  install_climbing_window "$tmp/bin"

  local rc=0 err
  err=$(run_settle "$tmp" --out "$tmp/absent/probe.jsonl" --interval 1 --duration 1 \
    2>&1 >/dev/null) || rc=$?

  # Discovered after a fifteen-minute probe rather than before it is the wrong
  # time to learn the path was wrong.
  assert_eq "absent directory: exits 2" "2" "$rc"
  assert_contains "absent directory: names the directory" "absent" "$err"

  rm -rf "$tmp"
}

test_rejects_a_non_numeric_interval() {
  local tmp
  tmp=$(mktemp -d)
  install_climbing_window "$tmp/bin"

  local rc=0 err
  err=$(run_settle "$tmp" --out "$tmp/probe.jsonl" --interval half --duration 1 \
    2>&1 >/dev/null) || rc=$?

  assert_eq "bad interval: exits 2" "2" "$rc"
  assert_contains "bad interval: names the argument" "--interval" "$err"

  rm -rf "$tmp"
}

test_rejects_a_zero_interval() {
  local tmp
  tmp=$(mktemp -d)
  install_climbing_window "$tmp/bin"

  local rc=0 err
  # A zero interval polls the endpoint as fast as curl returns, which is a
  # denial of service against the account being measured.
  err=$(run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 0 --duration 1 \
    2>&1 >/dev/null) || rc=$?

  assert_eq "zero interval: exits 2" "2" "$rc"
  assert_contains "zero interval: names the argument" "--interval" "$err"

  rm -rf "$tmp"
}

test_reports_a_multi_word_reason_whole() {
  local tmp
  tmp=$(mktemp -d)
  install_failing_window "$tmp/bin"

  run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 0 \
    >/dev/null 2>"$tmp/err" || true

  # `HTTP 401` truncated to `HTTP` is how a probe reports being rate-limited
  # off the endpoint as an unspecified failure.
  assert_contains "multi-word reason: reported whole" "HTTP 401" "$(cat "$tmp/err")"

  rm -rf "$tmp"
}

test_gives_up_when_the_endpoint_keeps_refusing() {
  local tmp
  tmp=$(mktemp -d)
  install_failing_window "$tmp/bin"

  local rc=0
  run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 30 \
    >/dev/null 2>"$tmp/err" || rc=$?

  # A probe being refused is measuring nothing, and asking 31 times over half a
  # minute is how a rate limit turns into a longer one.
  assert_nonzero_exit "keeps refusing: exits non-zero" "$rc"
  assert_eq "keeps refusing: stops at the fifth refusal" "5" \
    "$(wc -l <"$tmp/probe.jsonl")"
  assert_contains "keeps refusing: says why it stopped" "in a row" \
    "$(cat "$tmp/err")"

  rm -rf "$tmp"
}

test_a_recovered_poll_clears_the_run_of_failures() {
  local tmp
  tmp=$(mktemp -d)
  mkdir -p "$tmp/bin"
  # Fails four times, recovers, then fails four more: eight failures, never
  # five in a row, so the probe runs to the end. This is the shape a
  # rate-limited endpoint actually produced.
  cat >"$tmp/bin/window" <<'EOF'
#!/usr/bin/env bash
counter_file="${STUB_COUNTER:?}"
n=$(cat "$counter_file" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" >"$counter_file"
if [[ $n -eq 5 ]]; then
  jq -n -c '{polled_at: "ok", error: null,
             five_hour: {utilization: 33, resets_at: "2026-08-04T05:00:00Z"},
             seven_day: null, raw: {}}'
  exit 0
fi
jq -n -c '{polled_at: "no", error: "HTTP 429", five_hour: null, seven_day: null, raw: {}}'
exit 1
EOF
  chmod +x "$tmp/bin/window"

  local rc=0
  run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 8 \
    >/dev/null 2>"$tmp/err" || rc=$?

  assert_eq "recovery clears the run: all nine polls taken" "9" \
    "$(wc -l <"$tmp/probe.jsonl")"
  assert_nonzero_exit "recovery clears the run: still exits non-zero" "$rc"
  assert_contains "recovery clears the run: counts every failure" "8 of 9" \
    "$(cat "$tmp/err")"

  rm -rf "$tmp"
}

test_records_a_window_turnover_without_interpreting_it() {
  local tmp
  tmp=$(mktemp -d)
  mkdir -p "$tmp/bin"
  # Utilization drops and `resets_at` jumps forward: the window turned over
  # while the probe ran, so readings on either side belong to different
  # windows. The probe records both and draws no conclusion — whoever reads
  # the series sees the turnover in the rows, with every reading in view
  # rather than one at a time.
  cat >"$tmp/bin/window" <<'EOF'
#!/usr/bin/env bash
counter_file="${STUB_COUNTER:?}"
n=$(cat "$counter_file" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" >"$counter_file"
if [[ $n -le 1 ]]; then
  jq -n -c '{polled_at: "a", error: null,
             five_hour: {utilization: 90, resets_at: "2026-08-04T05:00:00Z"},
             seven_day: null, raw: {}}'
else
  jq -n -c '{polled_at: "b", error: null,
             five_hour: {utilization: 2, resets_at: "2026-08-04T10:00:00Z"},
             seven_day: null, raw: {}}'
fi
EOF
  chmod +x "$tmp/bin/window"

  local rc=0
  run_settle "$tmp" --out "$tmp/probe.jsonl" --interval 1 --duration 1 \
    >"$tmp/out" 2>"$tmp/err" || rc=$?

  assert_eq "turnover: every poll worked, so it exits zero" "0" "$rc"
  assert_eq "turnover: both reset times survive into the series" \
    "2026-08-04T05:00:00Z 2026-08-04T10:00:00Z" \
    "$(jq -r '.five_hour.resets_at' "$tmp/probe.jsonl" | tr '\n' ' ' | sed 's/ $//')"

  rm -rf "$tmp"
}

test_one_row_per_poll
test_snapshot_kept_verbatim
test_failed_poll_is_recorded_and_reported
test_refuses_an_existing_probe_file
test_keeps_the_reason_a_poller_that_emitted_nothing_gave
test_says_so_when_a_silent_poller_gave_no_reason_either
test_progress_goes_to_stderr_not_the_file
test_rejects_a_missing_out_path
test_rejects_a_directory_that_does_not_exist
test_rejects_a_non_numeric_interval
test_rejects_a_zero_interval
test_reports_a_multi_word_reason_whole
test_gives_up_when_the_endpoint_keeps_refusing
test_a_recovered_poll_clears_the_run_of_failures
test_records_a_window_turnover_without_interpreting_it

printf '\n%d passed, %d failed\n' "$pass_count" "$fail_count"
if [[ $fail_count -gt 0 ]]; then
  printf 'failed: %s\n' "${failures[@]}" >&2
  exit 1
fi
