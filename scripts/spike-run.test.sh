#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The ceiling is required of every run, so it belongs in the base invocation.
# The value is irrelevant here: the stub claude reports whatever cost the case
# needs and never approaches it.
SPIKE_RUN=(bash "$SCRIPT_DIR/spike-run.sh" --max-budget-usd 5)

# No case may reach the live usage endpoint. The suite would spend rate window
# it is not measuring, and results would turn on whether the host running the
# tests happens to be logged in. Cases that exercise the poll point
# SPIKE_WINDOW at a stub; every other case gets this, which resolves to
# nothing.
export SPIKE_WINDOW="$SCRIPT_DIR/no-such-window-poller"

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

# Write a stub `claude` into $1/claude.  Behaviour is controlled by env vars
# CLAUDE_STUB_OUTPUT (what to print, defaults to {}) and CLAUDE_STUB_EXIT
# (exit code, defaults to 0).  The stub always writes a one-line transcript.
install_stub() {
  local bin_dir="$1"
  mkdir -p "$bin_dir"
  cat >"$bin_dir/claude" <<'STUBEOF'
#!/usr/bin/env bash
session_id=""
is_version=false
args=("$@")
i=0
while [[ $i -lt ${#args[@]} ]]; do
  case "${args[$i]}" in
    --version) is_version=true ;;
    --session-id) i=$((i + 1)); session_id="${args[$i]:-}" ;;
  esac
  i=$((i + 1))
done

if $is_version; then
  echo "claude 1.0.0-stub"
  exit 0
fi

if [[ -n "${session_id}" && -n "${CLAUDE_CONFIG_DIR:-}" ]]; then
  mkdir -p "$CLAUDE_CONFIG_DIR/projects/stub-project"
  echo '{"type":"assistant","content":"stub transcript line"}' \
    >"$CLAUDE_CONFIG_DIR/projects/stub-project/${session_id}.jsonl"
fi

if [[ -n "${CLAUDE_STUB_OUTPUT:-}" ]]; then
  printf '%s\n' "$CLAUDE_STUB_OUTPUT"
else
  printf '{}\n'
fi
exit "${CLAUDE_STUB_EXIT:-0}"
STUBEOF
  chmod +x "$bin_dir/claude"
}

# ---------------------------------------------------------------------------
# Case 1: successful run
# ---------------------------------------------------------------------------
test_success() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo" out_dir="$tmp/out"
  local task="$tmp/task.txt"
  install_stub "$bin_dir"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  local output
  output='{"type":"result","subtype":"success","is_error":false,"result":"done",'
  output+='"session_id":"x","num_turns":1,'
  output+='"usage":{"input_tokens":100,"output_tokens":50,'
  output+='"cache_creation_input_tokens":0,"cache_read_input_tokens":0},'
  output+='"modelUsage":{"claude-sonnet-4-5":{"input_tokens":100,"output_tokens":50}}}'

  local rc=0
  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" CLAUDE_STUB_OUTPUT="$output" \
    "${SPIKE_RUN[@]}" \
      --label test-success --task-file "$task" --repo "$repo" \
      --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
      >/dev/null 2>/dev/null || rc=$?

  local ledger="$out_dir/ledger.jsonl"
  if [[ ! -f "$ledger" ]]; then
    _fail "success: ledger exists" "yes" "no"
    return
  fi

  local row
  row=$(cat "$ledger")
  assert_eq "success: exit_code"              "0"       "$(jq -r '.exit_code'              <<<"$row")"
  assert_eq "success: is_error"               "false"   "$(jq -r '.is_error'               <<<"$row")"
  assert_eq "success: subtype"                "success" "$(jq -r '.subtype'                <<<"$row")"
  assert_eq "success: usage.input_tokens"     "100"     "$(jq -r '.usage.input_tokens'     <<<"$row")"
  assert_eq "success: usage.output_tokens"    "50"      "$(jq -r '.usage.output_tokens'    <<<"$row")"
  assert_eq "success: transcript_lines"       "1"       "$(jq -r '.transcript_lines'       <<<"$row")"
  local tp
  tp=$(jq -r '.transcript_path' <<<"$row")
  assert_ne "success: transcript_path non-empty" "" "$tp"
}

# ---------------------------------------------------------------------------
# Case 2: rate-limited run (is_error true, api_error_status 429, exit 0)
# ---------------------------------------------------------------------------
test_rate_limited() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo" out_dir="$tmp/out"
  local task="$tmp/task.txt"
  install_stub "$bin_dir"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  local output='{"type":"result","subtype":"api_error","is_error":true,"api_error_status":429}'

  local rc=0
  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    CLAUDE_STUB_OUTPUT="$output" CLAUDE_STUB_EXIT="0" \
    "${SPIKE_RUN[@]}" \
      --label test-rate-limited --task-file "$task" --repo "$repo" \
      --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
      >/dev/null 2>/dev/null || rc=$?

  local ledger="$out_dir/ledger.jsonl"
  if [[ ! -f "$ledger" ]]; then
    _fail "rate-limited: ledger exists" "yes" "no"
    return
  fi

  local row
  row=$(cat "$ledger")
  assert_eq "rate-limited: is_error"         "true" "$(jq -r '.is_error'         <<<"$row")"
  assert_eq "rate-limited: api_error_status" "429"  "$(jq -r '.api_error_status' <<<"$row")"
  assert_eq "rate-limited: exit_code"        "0"    "$(jq -r '.exit_code'        <<<"$row")"
}

# ---------------------------------------------------------------------------
# Case 3: non-JSON output, stub exits 1
# ---------------------------------------------------------------------------
test_non_json() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo" out_dir="$tmp/out"
  local task="$tmp/task.txt"
  install_stub "$bin_dir"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  local plain_text="claude: fatal error: something went wrong"

  local rc=0
  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    CLAUDE_STUB_OUTPUT="$plain_text" CLAUDE_STUB_EXIT="1" \
    "${SPIKE_RUN[@]}" \
      --label test-non-json --task-file "$task" --repo "$repo" \
      --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
      >/dev/null 2>/dev/null || rc=$?

  local ledger="$out_dir/ledger.jsonl"
  if [[ ! -f "$ledger" ]]; then
    _fail "non-json: row appended" "yes" "no"
    return
  fi

  local line_count
  line_count=$(wc -l <"$ledger")
  assert_eq "non-json: row appended"  "1"  "$line_count"
  assert_eq "non-json: exit_code"     "1"  "$(jq -r '.exit_code' <"$ledger")"

  local unparsed
  unparsed=$(jq -r '.raw.unparsed' <"$ledger")
  assert_eq "non-json: raw.unparsed" "$plain_text" "$unparsed"
}

# ---------------------------------------------------------------------------
# Case 4: each required argument missing in turn
# ---------------------------------------------------------------------------
test_missing_args() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo"
  local task="$tmp/task.txt"
  install_stub "$bin_dir"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  # $1 = arg name (for labelling), remaining args = the COMPLETE set minus $1
  _check_missing() {
    local arg_name="$1"; shift
    local out_dir="$tmp/out-$arg_name"
    local stderr_file="$tmp/stderr-$arg_name.txt"
    local rc=0
    PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
      "${SPIKE_RUN[@]}" "$@" --out-dir "$out_dir" \
        >/dev/null 2>"$stderr_file" || rc=$?
    assert_nonzero_exit "missing --$arg_name: non-zero exit" "$rc"
    if grep -qF "$arg_name" "$stderr_file"; then
      _pass "missing --$arg_name: stderr names arg"
    else
      _fail "missing --$arg_name: stderr names arg" \
        "*$arg_name*" "$(cat "$stderr_file")"
    fi
    if [[ ! -f "$out_dir/ledger.jsonl" ]]; then
      _pass "missing --$arg_name: no row appended"
    else
      _fail "missing --$arg_name: no row appended" "no ledger" "ledger exists"
    fi
  }

  _check_missing label \
    --task-file "$task" --repo "$repo" --model sonnet --permission-mode acceptEdits

  _check_missing task-file \
    --label x --repo "$repo" --model sonnet --permission-mode acceptEdits

  _check_missing repo \
    --label x --task-file "$task" --model sonnet --permission-mode acceptEdits

  _check_missing model \
    --label x --task-file "$task" --repo "$repo" --permission-mode acceptEdits

  _check_missing permission-mode \
    --label x --task-file "$task" --repo "$repo" --model sonnet
}

# ---------------------------------------------------------------------------
# Case 5: empty task file
# ---------------------------------------------------------------------------
test_empty_task() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo" out_dir="$tmp/out"
  local task="$tmp/empty-task.txt"
  install_stub "$bin_dir"
  mkdir -p "$repo" "$claude_cfg"
  touch "$task"   # zero-byte file

  local rc=0
  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    "${SPIKE_RUN[@]}" \
      --label test-empty --task-file "$task" --repo "$repo" \
      --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
      >/dev/null 2>/dev/null || rc=$?

  assert_nonzero_exit "empty-task: non-zero exit" "$rc"
  if [[ ! -f "$out_dir/ledger.jsonl" ]]; then
    _pass "empty-task: no row appended"
  else
    _fail "empty-task: no row appended" "no ledger" "ledger exists"
  fi
}

# ---------------------------------------------------------------------------
# Case 6: --repo contains --out-dir
# ---------------------------------------------------------------------------
test_repo_contains_outdir() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo"
  local task="$tmp/task.txt"
  local out_dir="$tmp/repo/spikes"   # inside repo — the forbidden case
  install_stub "$bin_dir"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  local rc=0
  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    "${SPIKE_RUN[@]}" \
      --label test-containment --task-file "$task" --repo "$repo" \
      --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
      >/dev/null 2>/dev/null || rc=$?

  assert_nonzero_exit "repo-contains-outdir: non-zero exit" "$rc"
  if [[ ! -f "$out_dir/ledger.jsonl" ]]; then
    _pass "repo-contains-outdir: no row appended"
  else
    _fail "repo-contains-outdir: no row appended" "no ledger" "ledger exists"
  fi
}

# ---------------------------------------------------------------------------
# Case 7: twenty concurrent successful runs share one out-dir
# ---------------------------------------------------------------------------
test_concurrent() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo" out_dir="$tmp/out"
  local task="$tmp/task.txt"
  install_stub "$bin_dir"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  local output
  output='{"type":"result","subtype":"success","is_error":false,"result":"done",'
  output+='"session_id":"x","num_turns":1,'
  output+='"usage":{"input_tokens":10,"output_tokens":5,'
  output+='"cache_creation_input_tokens":0,"cache_read_input_tokens":0},'
  output+='"modelUsage":{}}'

  declare -a pids=()
  local i
  for i in $(seq 1 20); do
    (
      PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
        CLAUDE_STUB_OUTPUT="$output" \
        "${SPIKE_RUN[@]}" \
          --label "concurrent-$i" --task-file "$task" --repo "$repo" \
          --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
          >/dev/null 2>/dev/null
    ) &
    pids+=($!)
  done

  local concurrent_fail=0
  for pid in "${pids[@]}"; do
    wait "$pid" || concurrent_fail=$((concurrent_fail + 1))
  done
  if [[ $concurrent_fail -gt 0 ]]; then
    _fail "concurrent: all runs succeeded" "0 failures" "$concurrent_fail failures"
  fi

  local ledger="$out_dir/ledger.jsonl"
  if [[ ! -f "$ledger" ]]; then
    _fail "concurrent: ledger exists" "yes" "no"
    return
  fi

  local line_count
  line_count=$(wc -l <"$ledger")
  assert_eq "concurrent: 20 lines in ledger" "20" "$line_count"

  local bad_json=0
  while IFS= read -r line; do
    if ! jq -e . <<<"$line" >/dev/null 2>&1; then
      bad_json=$((bad_json + 1))
    fi
  done <"$ledger"
  assert_eq "concurrent: all lines parse as JSON" "0" "$bad_json"

  local distinct
  distinct=$(jq -r '.label' <"$ledger" | sort -u | wc -l)
  assert_eq "concurrent: 20 distinct labels" "20" "$distinct"
}

# Write a stub poller to $1, to be named in SPIKE_WINDOW. It answers from
# WINDOW_STUB_BEFORE on its first call and WINDOW_STUB_AFTER on its second,
# counting calls in a file, and exits non-zero when the snapshot it returns
# carries an error — the real poller's contract.
install_window_stub() {
  local stub="$1"
  mkdir -p "$(dirname "$stub")"
  cat >"$stub" <<'STUBEOF'
#!/usr/bin/env bash
counter="${WINDOW_STUB_COUNTER:?}"
calls=0
[[ -f "$counter" ]] && calls=$(<"$counter")
calls=$((calls + 1))
printf '%s' "$calls" >"$counter"

if [[ $calls -eq 1 ]]; then
  snapshot="${WINDOW_STUB_BEFORE:-}"
else
  snapshot="${WINDOW_STUB_AFTER:-}"
fi

printf '%s\n' "$snapshot"
if [[ -z "$snapshot" ]] || jq -e '.error != null' <<<"$snapshot" >/dev/null 2>&1; then
  exit 1
fi
STUBEOF
  chmod +x "$stub"
}

window_snapshot() {
  local utilization="$1" resets_at="$2"
  jq -n -c --argjson u "$utilization" --arg r "$resets_at" \
    '{polled_at: "2026-07-26T09:00:00Z", token_source: "credentials", error: null,
      five_hour: {utilization: $u, resets_at: $r},
      # Jitter varies per poll here too, the way the live endpoint reports it.
      seven_day: {utilization: 12, resets_at: "2026-07-28T23:00:00.\($u)0000+00:00"},
      limits: [], raw: {}}'
}

# ---------------------------------------------------------------------------
# Case 8: the window is read either side of the run, and the delta recorded
# ---------------------------------------------------------------------------
test_window_delta() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo" out_dir="$tmp/out"
  local task="$tmp/task.txt" poller="$tmp/window-stub.sh"
  install_stub "$bin_dir"
  install_window_stub "$poller"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  # The same reset instant, reported twice with the sub-second jitter the live
  # endpoint applies per request. Compared as strings these never match, and
  # every delta comes back null.
  local rc=0
  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    CLAUDE_STUB_OUTPUT='{"type":"result","subtype":"success","is_error":false}' \
    WINDOW_STUB_COUNTER="$tmp/counter" \
    WINDOW_STUB_BEFORE="$(window_snapshot 10 "2026-07-26T12:50:00.062819+00:00")" \
    WINDOW_STUB_AFTER="$(window_snapshot 14 "2026-07-26T12:50:00.727008+00:00")" \
    SPIKE_WINDOW="$poller" \
    "${SPIKE_RUN[@]}" \
      --label test-window --task-file "$task" --repo "$repo" \
      --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
      >/dev/null 2>/dev/null || rc=$?

  local ledger="$out_dir/ledger.jsonl"
  if [[ ! -f "$ledger" ]]; then
    _fail "window: ledger exists" "yes" "no"
    return
  fi

  local row
  row=$(cat "$ledger")
  assert_eq "window: run succeeded"        "0"    "$rc"
  assert_eq "window: before utilization"   "true" "$(jq -r '.window_before.five_hour.utilization == 10' <<<"$row")"
  assert_eq "window: after utilization"    "true" "$(jq -r '.window_after.five_hour.utilization == 14'  <<<"$row")"
  assert_eq "window: five_hour delta"      "true" "$(jq -r '.window_delta.five_hour == 4'               <<<"$row")"
  assert_eq "window: seven_day delta"      "true" "$(jq -r '.window_delta.seven_day == 0'               <<<"$row")"
}

# ---------------------------------------------------------------------------
# Case 9: the window resets mid-run, so the difference means nothing
# ---------------------------------------------------------------------------
test_window_reset_boundary() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo" out_dir="$tmp/out"
  local task="$tmp/task.txt" poller="$tmp/window-stub.sh"
  install_stub "$bin_dir"
  install_window_stub "$poller"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    CLAUDE_STUB_OUTPUT='{"type":"result","subtype":"success","is_error":false}' \
    WINDOW_STUB_COUNTER="$tmp/counter" \
    WINDOW_STUB_BEFORE="$(window_snapshot 96 "2026-07-26T12:49:59+00:00")" \
    WINDOW_STUB_AFTER="$(window_snapshot 3 "2026-07-26T17:49:59+00:00")" \
    SPIKE_WINDOW="$poller" \
    "${SPIKE_RUN[@]}" \
      --label test-window-reset --task-file "$task" --repo "$repo" \
      --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
      >/dev/null 2>/dev/null || true

  local row
  row=$(cat "$out_dir/ledger.jsonl")
  # 3 minus 96 is not what the run took from the window; it is a new window.
  assert_eq "window-reset: five_hour delta null" "null" "$(jq -r '.window_delta.five_hour' <<<"$row")"
  assert_eq "window-reset: seven_day delta kept" "true" "$(jq -r '.window_delta.seven_day == 0' <<<"$row")"
  assert_eq "window-reset: before still recorded" "true" \
    "$(jq -r '.window_before.five_hour.utilization == 96' <<<"$row")"
}

# ---------------------------------------------------------------------------
# Case 10: a poll that fails does not take the run with it
# ---------------------------------------------------------------------------
test_window_poll_failure() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo" out_dir="$tmp/out"
  local task="$tmp/task.txt" poller="$tmp/window-stub.sh"
  install_stub "$bin_dir"
  install_window_stub "$poller"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  local failed_snapshot
  failed_snapshot=$(jq -n -c '{polled_at: "2026-07-26T09:00:00Z", token_source: "credentials",
                               error: "HTTP 401", five_hour: null, seven_day: null,
                               limits: null, raw: {}}')

  local rc=0
  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    CLAUDE_STUB_OUTPUT='{"type":"result","subtype":"success","is_error":false}' \
    WINDOW_STUB_COUNTER="$tmp/counter" \
    WINDOW_STUB_BEFORE="$failed_snapshot" \
    WINDOW_STUB_AFTER="$(window_snapshot 14 "2026-07-26T12:49:59+00:00")" \
    SPIKE_WINDOW="$poller" \
    "${SPIKE_RUN[@]}" \
      --label test-window-fail --task-file "$task" --repo "$repo" \
      --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
      >/dev/null 2>/dev/null || rc=$?

  local row
  row=$(cat "$out_dir/ledger.jsonl")
  assert_eq "window-fail: run still succeeded" "0"        "$rc"
  assert_eq "window-fail: error recorded"      "HTTP 401" "$(jq -r '.window_before.error' <<<"$row")"
  assert_eq "window-fail: delta null"          "null"     "$(jq -r '.window_delta.five_hour' <<<"$row")"
}

# ---------------------------------------------------------------------------
# Case 11: no poller resolves at all — the suite default
# ---------------------------------------------------------------------------
test_window_poller_missing() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo" out_dir="$tmp/out"
  local task="$tmp/task.txt"
  install_stub "$bin_dir"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  local rc=0
  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    CLAUDE_STUB_OUTPUT='{"type":"result","subtype":"success","is_error":false}' \
    "${SPIKE_RUN[@]}" \
      --label test-window-absent --task-file "$task" --repo "$repo" \
      --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
      >/dev/null 2>/dev/null || rc=$?

  local ledger="$out_dir/ledger.jsonl"
  if [[ ! -f "$ledger" ]]; then
    _fail "window-absent: row appended" "yes" "no"
    return
  fi

  local row
  row=$(cat "$ledger")
  assert_eq "window-absent: run still succeeded" "0"    "$rc"
  assert_ne "window-absent: error recorded"      "null" "$(jq -r '.window_before.error' <<<"$row")"
  # Without the poller's own words, a worker holding no token and a worker with
  # no route to the API leave identical rows.
  assert_ne "window-absent: stderr carried"      ""     "$(jq -r '.window_before.stderr' <<<"$row")"
}

# ---------------------------------------------------------------------------
# Case 12: a snapshot whose windows are not objects
# ---------------------------------------------------------------------------
test_window_snapshot_malformed() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local bin_dir="$tmp/bin" claude_cfg="$tmp/cfg" repo="$tmp/repo" out_dir="$tmp/out"
  local task="$tmp/task.txt" poller="$tmp/window-stub.sh"
  install_stub "$bin_dir"
  install_window_stub "$poller"
  mkdir -p "$repo" "$claude_cfg"
  echo "Do the thing." >"$task"

  # The endpoint reporting a bare number where an object was, which reaches the
  # delta as `42 | .resets_at` — an uncaught jq error that would take the whole
  # row with it, for a run whose allowance has already been spent.
  local scalar_windows='{"polled_at":"2026-07-26T09:00:00Z","token_source":"credentials",'
  scalar_windows+='"error":null,"five_hour":42,"seven_day":"12%","raw":{}}'

  local rc=0
  PATH="$bin_dir:$PATH" CLAUDE_CONFIG_DIR="$claude_cfg" \
    CLAUDE_STUB_OUTPUT='{"type":"result","subtype":"success","is_error":false}' \
    WINDOW_STUB_COUNTER="$tmp/counter" \
    WINDOW_STUB_BEFORE="$scalar_windows" \
    WINDOW_STUB_AFTER="$scalar_windows" \
    SPIKE_WINDOW="$poller" \
    "${SPIKE_RUN[@]}" \
      --label test-window-malformed --task-file "$task" --repo "$repo" \
      --model sonnet --permission-mode acceptEdits --out-dir "$out_dir" \
      >/dev/null 2>/dev/null || rc=$?

  local ledger="$out_dir/ledger.jsonl"
  if [[ ! -f "$ledger" ]]; then
    _fail "window-malformed: row appended" "yes" "no"
    return
  fi

  local row
  row=$(cat "$ledger")
  assert_eq "window-malformed: run still succeeded" "0"    "$rc"
  assert_eq "window-malformed: five_hour delta null" "null" "$(jq -r '.window_delta.five_hour' <<<"$row")"
  assert_eq "window-malformed: seven_day delta null" "null" "$(jq -r '.window_delta.seven_day' <<<"$row")"
  assert_eq "window-malformed: snapshot kept"        "42"   "$(jq -r '.window_before.five_hour' <<<"$row")"
}

# ---------------------------------------------------------------------------
# Run all cases
# ---------------------------------------------------------------------------
test_success
test_rate_limited
test_non_json
test_missing_args
test_empty_task
test_repo_contains_outdir
test_concurrent
test_window_delta
test_window_reset_boundary
test_window_poll_failure
test_window_poller_missing
test_window_snapshot_malformed

echo ""
printf 'Results: %d passed, %d failed\n' "$pass_count" "$fail_count"

if [[ $fail_count -gt 0 ]]; then
  echo "Failed cases:" >&2
  for f in "${failures[@]}"; do
    printf '  - %s\n' "$f" >&2
  done
  exit 1
fi
