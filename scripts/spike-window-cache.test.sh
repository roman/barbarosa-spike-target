#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPIKE_WINDOW_CACHE="$SCRIPT_DIR/spike-window-cache.sh"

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

# A poller that always succeeds and returns a snapshot with known field values.
install_ok_window() {
  local bin_dir="$1"
  mkdir -p "$bin_dir"
  cat >"$bin_dir/window" <<'EOF'
#!/usr/bin/env bash
jq -n -c '{
  polled_at: "2026-08-04T10:00:00Z",
  token_source: "credentials",
  error: null,
  five_hour: {utilization: 42, resets_at: "2026-08-04T15:00:00Z"},
  seven_day:  {utilization: 70, resets_at:  "2026-08-05T22:59:59Z"},
  raw: {}
}'
EOF
  chmod +x "$bin_dir/window"
}

# A poller that always fails: emits an error snapshot on stdout and exits non-zero.
install_failing_window() {
  local bin_dir="$1"
  mkdir -p "$bin_dir"
  cat >"$bin_dir/window" <<'EOF'
#!/usr/bin/env bash
jq -n -c '{
  polled_at: "2026-08-04T10:00:00Z",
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

# Invoke the script under test with the stub poller from the given directory.
run_cache() {
  local stub_dir="$1"
  shift
  SPIKE_WINDOW="$stub_dir/bin/window" bash "$SPIKE_WINDOW_CACHE" "$@"
}

# Write a valid snapshot to a cache file with a mtime 100 seconds in the past,
# so that every TTL treats it as stale.
seed_stale_cache() {
  local cache_file="$1"
  jq -n -c '{
    polled_at: "2026-08-04T09:00:00Z",
    token_source: "credentials",
    error: null,
    five_hour: {utilization: 10, resets_at: "2026-08-04T14:00:00Z"},
    seven_day:  {utilization: 50, resets_at: "2026-08-05T22:59:59Z"},
    raw: {}
  }' >"$cache_file"
  touch -d "100 seconds ago" "$cache_file"
}

test_miss_state() {
  local tmp
  tmp=$(mktemp -d)
  install_ok_window "$tmp/bin"

  local rc=0 out
  out=$(run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds 60 2>/dev/null) || rc=$?

  assert_eq "miss: exits zero"       "0"    "$rc"
  assert_eq "miss: state is miss"    "miss" "$(jq -r '.cache.state' <<<"$out")"
  assert_eq "miss: age_seconds is 0" "0"    "$(jq -r '.cache.age_seconds' <<<"$out")"

  rm -rf "$tmp"
}

test_hit_state() {
  local tmp
  tmp=$(mktemp -d)
  install_ok_window "$tmp/bin"

  # Prime the cache; a second call with the same TTL should hit it.
  run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds 60 >/dev/null 2>&1

  local rc=0 out
  out=$(run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds 60 2>/dev/null) || rc=$?

  assert_eq "hit: exits zero"    "0"   "$rc"
  assert_eq "hit: state is hit"  "hit" "$(jq -r '.cache.state' <<<"$out")"

  rm -rf "$tmp"
}

test_refreshed_state() {
  local tmp
  tmp=$(mktemp -d)
  install_ok_window "$tmp/bin"
  seed_stale_cache "$tmp/cache.json"

  # TTL=0 means age (100s) is never < 0, so the script always treats the file
  # as stale and tries to refresh.
  local rc=0 out
  out=$(run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds 0 2>/dev/null) || rc=$?

  assert_eq "refreshed: exits zero"         "0"         "$rc"
  assert_eq "refreshed: state is refreshed" "refreshed" "$(jq -r '.cache.state' <<<"$out")"
  assert_eq "refreshed: age_seconds is 0"   "0"         "$(jq -r '.cache.age_seconds' <<<"$out")"

  rm -rf "$tmp"
}

test_stale_state() {
  local tmp
  tmp=$(mktemp -d)
  install_failing_window "$tmp/bin"
  seed_stale_cache "$tmp/cache.json"

  local rc=0 out
  out=$(run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds 0 2>/dev/null) || rc=$?

  assert_eq      "stale: exits zero"        "0"      "$rc"
  assert_eq      "stale: state is stale"    "stale"  "$(jq -r '.cache.state' <<<"$out")"
  assert_contains "stale: refresh_error set" "HTTP 401" "$(jq -r '.refresh_error' <<<"$out")"

  rm -rf "$tmp"
}

test_error_snapshot_not_cached() {
  local tmp
  tmp=$(mktemp -d)
  install_failing_window "$tmp/bin"

  run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds 60 \
    >/dev/null 2>/dev/null || true

  local exists="false"
  [[ -f "$tmp/cache.json" ]] && exists="true" || true

  assert_eq "error not cached: cache file absent" "false" "$exists"

  rm -rf "$tmp"
}

test_cold_cache_failing_poller_exits_nonzero() {
  local tmp
  tmp=$(mktemp -d)
  install_failing_window "$tmp/bin"

  local rc=0 out
  out=$(run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds 60 2>/dev/null) || rc=$?

  assert_nonzero_exit "cold fail: exits non-zero"              "$rc"
  assert_contains     "cold fail: snapshot printed on stdout"  "polled_at" "$out"

  rm -rf "$tmp"
}

test_poller_keys_on_miss() {
  local tmp
  tmp=$(mktemp -d)
  install_ok_window "$tmp/bin"

  local out
  out=$(run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds 60 2>/dev/null)

  assert_eq "miss keys: five_hour.utilization accessible" "42" \
    "$(jq -r '.five_hour.utilization' <<<"$out")"

  rm -rf "$tmp"
}

test_poller_keys_on_hit() {
  local tmp
  tmp=$(mktemp -d)
  install_ok_window "$tmp/bin"

  run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds 60 >/dev/null 2>&1

  local out
  out=$(run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds 60 2>/dev/null)

  assert_eq "hit keys: five_hour.utilization accessible" "42" \
    "$(jq -r '.five_hour.utilization' <<<"$out")"

  rm -rf "$tmp"
}

test_rejects_non_numeric_ttl() {
  local tmp
  tmp=$(mktemp -d)
  install_ok_window "$tmp/bin"

  local rc=0 err
  err=$(run_cache "$tmp" --cache-file "$tmp/cache.json" --ttl-seconds half \
    2>&1 >/dev/null) || rc=$?

  assert_nonzero_exit "bad ttl: exits non-zero"           "$rc"
  assert_contains     "bad ttl: names the flag on stderr" "--ttl-seconds" "$err"

  rm -rf "$tmp"
}

test_rejects_nonexistent_cache_dir() {
  local tmp
  tmp=$(mktemp -d)
  install_ok_window "$tmp/bin"

  local rc=0 err
  err=$(run_cache "$tmp" --cache-file "$tmp/absent/cache.json" --ttl-seconds 60 \
    2>&1 >/dev/null) || rc=$?

  assert_nonzero_exit "absent dir: exits non-zero"            "$rc"
  assert_contains     "absent dir: names the dir on stderr"   "absent" "$err"

  rm -rf "$tmp"
}

test_concurrent_callers_poll_once() {
  local tmp
  tmp=$(mktemp -d)
  mkdir -p "$tmp/bin"
  # The stub sleeps long enough for a second caller to arrive at the flock
  # before the first one finishes, then records each invocation in a counter
  # file.  The second caller finds a warm cache after acquiring the lock and
  # serves a hit without polling.
  cat >"$tmp/bin/window" <<'EOF'
#!/usr/bin/env bash
sleep 0.5
echo "polled" >>"${STUB_COUNTER:?}"
jq -n -c '{
  polled_at: "2026-08-04T10:00:00Z",
  token_source: "credentials",
  error: null,
  five_hour: {utilization: 42, resets_at: "2026-08-04T15:00:00Z"},
  seven_day:  {utilization: 70, resets_at:  "2026-08-05T22:59:59Z"},
  raw: {}
}'
EOF
  chmod +x "$tmp/bin/window"

  local counter="$tmp/counter"
  local pid1 pid2

  SPIKE_WINDOW="$tmp/bin/window" STUB_COUNTER="$counter" \
    bash "$SPIKE_WINDOW_CACHE" \
    --cache-file "$tmp/cache.json" --ttl-seconds 60 >/dev/null 2>/dev/null &
  pid1=$!
  SPIKE_WINDOW="$tmp/bin/window" STUB_COUNTER="$counter" \
    bash "$SPIKE_WINDOW_CACHE" \
    --cache-file "$tmp/cache.json" --ttl-seconds 60 >/dev/null 2>/dev/null &
  pid2=$!

  wait "$pid1" "$pid2"

  local line_count="0"
  [[ -f "$counter" ]] && line_count="$(wc -l <"$counter")" || true

  assert_eq "concurrent: poller invoked exactly once" "1" "$line_count"

  rm -rf "$tmp"
}

test_miss_state
test_hit_state
test_refreshed_state
test_stale_state
test_error_snapshot_not_cached
test_cold_cache_failing_poller_exits_nonzero
test_poller_keys_on_miss
test_poller_keys_on_hit
test_rejects_non_numeric_ttl
test_rejects_nonexistent_cache_dir
test_concurrent_callers_poll_once

printf '\n%d passed, %d failed\n' "$pass_count" "$fail_count"
if [[ $fail_count -gt 0 ]]; then
  printf 'failed: %s\n' "${failures[@]}" >&2
  exit 1
fi
