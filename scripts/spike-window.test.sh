#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPIKE_WINDOW="$SCRIPT_DIR/spike-window.sh"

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

assert_ne() {
  local name="$1" not_expected="$2" got="$3"
  if [[ "$not_expected" != "$got" ]]; then _pass "$name"; else _fail "$name" "!= $not_expected" "$got"; fi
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

# A live-shaped response, trimmed to the fields the snapshot extracts plus one
# the doc did not record, so a snapshot that drops `limits` is visible here.
live_body() {
  cat <<'EOF'
{
  "five_hour": {"utilization": 9.0, "resets_at": "2026-07-26T12:49:59.669177+00:00",
                "limit_dollars": null, "used_dollars": null, "remaining_dollars": null},
  "seven_day": {"utilization": 12.0, "resets_at": "2026-07-28T23:00:00.669200+00:00",
                "limit_dollars": null, "used_dollars": null, "remaining_dollars": null},
  "extra_usage": {"is_enabled": false},
  "limits": [
    {"kind": "session", "group": "session", "percent": 9, "severity": "normal",
     "resets_at": "2026-07-26T12:49:59.669177+00:00", "scope": null, "is_active": false},
    {"kind": "weekly_all", "group": "weekly", "percent": 12, "severity": "normal",
     "resets_at": "2026-07-28T23:00:00.669200+00:00", "scope": null, "is_active": true}
  ]
}
EOF
}

# Write a stub `curl` into $1/curl.  It records its argv and its stdin so a test
# can prove the token travelled by config rather than by command line, then
# honours CURL_STUB_BODY, CURL_STUB_STATUS and CURL_STUB_EXIT.
install_curl_stub() {
  local bin_dir="$1"
  mkdir -p "$bin_dir"
  cat >"$bin_dir/curl" <<'STUBEOF'
#!/usr/bin/env bash
out=""
args=("$@")
i=0
while [[ $i -lt ${#args[@]} ]]; do
  case "${args[$i]}" in
    --output) i=$((i + 1)); out="${args[$i]:-}" ;;
  esac
  i=$((i + 1))
done

if [[ -n "${CURL_STUB_ARGV_FILE:-}" ]]; then
  printf '%s\n' "$@" >"$CURL_STUB_ARGV_FILE"
fi

stdin_capture=$(cat)
if [[ -n "${CURL_STUB_STDIN_FILE:-}" ]]; then
  printf '%s\n' "$stdin_capture" >"$CURL_STUB_STDIN_FILE"
fi

if [[ -n "$out" ]]; then
  printf '%s' "${CURL_STUB_BODY:-}" >"$out"
else
  printf '%s' "${CURL_STUB_BODY:-}"
fi

printf '%s' "${CURL_STUB_STATUS:-200}"
exit "${CURL_STUB_EXIT:-0}"
STUBEOF
  chmod +x "$bin_dir/curl"
}

# ---------------------------------------------------------------------------
# Case 1: a usable reading
# ---------------------------------------------------------------------------
test_snapshot_shape() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin"
  install_curl_stub "$bin_dir"

  local rc=0 snapshot
  snapshot=$(PATH="$bin_dir:$PATH" CLAUDE_CODE_OAUTH_TOKEN="tok-abc" \
    CURL_STUB_BODY="$(live_body)" \
    bash "$SPIKE_WINDOW" 2>/dev/null) || rc=$?

  assert_eq "snapshot: exit 0"                "0"     "$rc"
  assert_eq "snapshot: error null"            "null"  "$(jq -r '.error'                  <<<"$snapshot")"
  # Compared by value: the endpoint returns 9.0 where a percentage reads as 9,
  # and how jq renders that is not what this case is about.
  assert_eq "snapshot: five_hour utilization" "true"  "$(jq -r '.five_hour.utilization == 9'  <<<"$snapshot")"
  assert_eq "snapshot: seven_day utilization" "true"  "$(jq -r '.seven_day.utilization == 12' <<<"$snapshot")"
  assert_eq "snapshot: five_hour resets_at"   "2026-07-26T12:49:59.669177+00:00" \
    "$(jq -r '.five_hour.resets_at' <<<"$snapshot")"
  # The response carries limits the five-hour and seven-day pair does not
  # expose, including a per-model weekly one that a governor reading only that
  # pair would sail into. They are not lifted out, so `raw` is where they have
  # to survive.
  assert_eq "snapshot: limits survive in raw" "2"     "$(jq -r '.raw.limits | length'    <<<"$snapshot")"
  assert_eq "snapshot: limits not duplicated" "null"  "$(jq -r '.limits'                 <<<"$snapshot")"
  assert_eq "snapshot: raw verbatim"          "false" "$(jq -r '.raw.extra_usage.is_enabled' <<<"$snapshot")"
  assert_ne "snapshot: polled_at set"         ""      "$(jq -r '.polled_at'              <<<"$snapshot")"
  assert_eq "snapshot: token_source"          "CLAUDE_CODE_OAUTH_TOKEN" \
    "$(jq -r '.token_source' <<<"$snapshot")"
}

# ---------------------------------------------------------------------------
# Case 2: the token reaches curl without passing through argv
# ---------------------------------------------------------------------------
test_token_not_in_argv() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin"
  install_curl_stub "$bin_dir"
  local argv_file="$tmp/argv.txt" stdin_file="$tmp/stdin.txt"

  PATH="$bin_dir:$PATH" CLAUDE_CODE_OAUTH_TOKEN="sk-secret-value" \
    CURL_STUB_BODY="$(live_body)" \
    CURL_STUB_ARGV_FILE="$argv_file" CURL_STUB_STDIN_FILE="$stdin_file" \
    bash "$SPIKE_WINDOW" >/dev/null 2>/dev/null || true

  assert_not_contains "token: absent from curl argv" "sk-secret-value" "$(cat "$argv_file")"
  assert_contains     "token: sent as a header"      "sk-secret-value" "$(cat "$stdin_file")"
  assert_contains     "token: beta header sent"      "anthropic-beta"  "$(cat "$stdin_file")"
}

# ---------------------------------------------------------------------------
# Case 3: the snapshot never prints the token
# ---------------------------------------------------------------------------
test_token_not_in_snapshot() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin"
  install_curl_stub "$bin_dir"

  local combined
  combined=$(PATH="$bin_dir:$PATH" CLAUDE_CODE_OAUTH_TOKEN="sk-secret-value" \
    CURL_STUB_BODY="$(live_body)" \
    bash "$SPIKE_WINDOW" 2>&1) || true

  assert_not_contains "output: no token in stdout or stderr" "sk-secret-value" "$combined"
}

# ---------------------------------------------------------------------------
# Case 4: token read from the credentials file when the env carries none
# ---------------------------------------------------------------------------
test_token_from_credentials() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg"
  install_curl_stub "$bin_dir"
  mkdir -p "$claude_cfg"
  echo '{"claudeAiOauth":{"accessToken":"file-token"}}' >"$claude_cfg/.credentials.json"
  local stdin_file="$tmp/stdin.txt"

  local snapshot rc=0
  snapshot=$(PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    CURL_STUB_BODY="$(live_body)" CURL_STUB_STDIN_FILE="$stdin_file" \
    env -u CLAUDE_CODE_OAUTH_TOKEN bash "$SPIKE_WINDOW" 2>/dev/null) || rc=$?

  assert_eq       "credentials: exit 0"       "0"             "$rc"
  assert_eq       "credentials: token_source" "credentials"   "$(jq -r '.token_source' <<<"$snapshot")"
  assert_contains "credentials: token sent"   "file-token"    "$(cat "$stdin_file")"
}

# ---------------------------------------------------------------------------
# Case 5: the env token wins over the credentials file
# ---------------------------------------------------------------------------
test_env_token_wins() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg"
  install_curl_stub "$bin_dir"
  mkdir -p "$claude_cfg"
  echo '{"claudeAiOauth":{"accessToken":"file-token"}}' >"$claude_cfg/.credentials.json"
  local stdin_file="$tmp/stdin.txt"

  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    CLAUDE_CODE_OAUTH_TOKEN="env-token" \
    CURL_STUB_BODY="$(live_body)" CURL_STUB_STDIN_FILE="$stdin_file" \
    bash "$SPIKE_WINDOW" >/dev/null 2>/dev/null || true

  assert_contains     "precedence: env token sent"  "env-token"  "$(cat "$stdin_file")"
  assert_not_contains "precedence: file token not"  "file-token" "$(cat "$stdin_file")"
}

# ---------------------------------------------------------------------------
# Case 6: no token anywhere
# ---------------------------------------------------------------------------
test_no_token() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg"
  install_curl_stub "$bin_dir"
  mkdir -p "$claude_cfg"

  local rc=0 stderr_file="$tmp/stderr.txt"
  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    env -u CLAUDE_CODE_OAUTH_TOKEN bash "$SPIKE_WINDOW" \
    >/dev/null 2>"$stderr_file" || rc=$?

  assert_nonzero_exit "no-token: non-zero exit" "$rc"
  assert_contains     "no-token: stderr explains" "token" "$(cat "$stderr_file")"
}

# ---------------------------------------------------------------------------
# Case 7: curl itself fails — the snapshot still prints, and reports the failure
# ---------------------------------------------------------------------------
test_curl_failure() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin"
  install_curl_stub "$bin_dir"

  local rc=0 snapshot
  snapshot=$(PATH="$bin_dir:$PATH" CLAUDE_CODE_OAUTH_TOKEN="tok" \
    CURL_STUB_BODY="" CURL_STUB_STATUS="000" CURL_STUB_EXIT="7" \
    bash "$SPIKE_WINDOW" 2>/dev/null) || rc=$?

  assert_nonzero_exit "curl-failure: non-zero exit" "$rc"
  assert_eq  "curl-failure: snapshot parses" "object" "$(jq -r 'type' <<<"$snapshot")"
  assert_ne  "curl-failure: error set"       "null"   "$(jq -r '.error'            <<<"$snapshot")"
  assert_eq  "curl-failure: no utilization"  "null"   "$(jq -r '.five_hour'        <<<"$snapshot")"
}

# ---------------------------------------------------------------------------
# Case 8: a non-2xx response
# ---------------------------------------------------------------------------
test_http_error() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin"
  install_curl_stub "$bin_dir"

  local rc=0 snapshot stderr_file="$tmp/stderr.txt"
  snapshot=$(PATH="$bin_dir:$PATH" CLAUDE_CODE_OAUTH_TOKEN="tok" \
    CURL_STUB_BODY='{"error":{"type":"authentication_error"}}' CURL_STUB_STATUS="401" \
    bash "$SPIKE_WINDOW" 2>"$stderr_file") || rc=$?

  assert_nonzero_exit "http-error: non-zero exit" "$rc"
  # A caller filtering for the utilization alone gets a null and no reason,
  # which is how a dead poll survives five minutes of sampling unnoticed.
  assert_contains "http-error: stderr names it" "401" "$(cat "$stderr_file")"
  assert_contains "http-error: error names status" "401" "$(jq -r '.error' <<<"$snapshot")"
  # The body is the only record of how the endpoint refuses, and it is
  # undocumented, so it survives even though the reading is unusable.
  assert_eq "http-error: raw preserved" "authentication_error" \
    "$(jq -r '.raw.error.type' <<<"$snapshot")"
}

# ---------------------------------------------------------------------------
# Case 9: the response shape moves
# ---------------------------------------------------------------------------
test_shape_moved() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin"
  install_curl_stub "$bin_dir"

  local rc=0 snapshot
  snapshot=$(PATH="$bin_dir:$PATH" CLAUDE_CODE_OAUTH_TOKEN="tok" \
    CURL_STUB_BODY='{"windows":{"session":{"percent":9}}}' \
    bash "$SPIKE_WINDOW" 2>/dev/null) || rc=$?

  assert_nonzero_exit "shape-moved: non-zero exit" "$rc"
  assert_ne "shape-moved: error set"    "null" "$(jq -r '.error' <<<"$snapshot")"
  assert_eq "shape-moved: raw preserved" "9"   "$(jq -r '.raw.windows.session.percent' <<<"$snapshot")"
}

# ---------------------------------------------------------------------------
# Case 10: a response that is not JSON at all
# ---------------------------------------------------------------------------
test_non_json() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin"
  install_curl_stub "$bin_dir"

  local rc=0 snapshot
  snapshot=$(PATH="$bin_dir:$PATH" CLAUDE_CODE_OAUTH_TOKEN="tok" \
    CURL_STUB_BODY='<html>502 Bad Gateway</html>' CURL_STUB_STATUS="502" \
    bash "$SPIKE_WINDOW" 2>/dev/null) || rc=$?

  assert_nonzero_exit "non-json: non-zero exit" "$rc"
  assert_contains "non-json: raw.unparsed holds body" "502 Bad Gateway" \
    "$(jq -r '.raw.unparsed' <<<"$snapshot")"
}

# ---------------------------------------------------------------------------
# Run all cases
# ---------------------------------------------------------------------------
test_snapshot_shape
test_token_not_in_argv
test_token_not_in_snapshot
test_token_from_credentials
test_env_token_wins
test_no_token
test_curl_failure
test_http_error
test_shape_moved
test_non_json

echo ""
printf 'Results: %d passed, %d failed\n' "$pass_count" "$fail_count"

if [[ $fail_count -gt 0 ]]; then
  echo "Failed cases:" >&2
  for f in "${failures[@]}"; do
    printf '  - %s\n' "$f" >&2
  done
  exit 1
fi
