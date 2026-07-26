#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The ceiling is required of every run, so it belongs in the base invocation.
# The value is irrelevant here: the stub claude reports whatever cost the case
# needs and never approaches it.
SPIKE_RUN=(bash "$SCRIPT_DIR/spike-run.sh" --max-budget-usd 5)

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

echo ""
printf 'Results: %d passed, %d failed\n' "$pass_count" "$fail_count"

if [[ $fail_count -gt 0 ]]; then
  echo "Failed cases:" >&2
  for f in "${failures[@]}"; do
    printf '  - %s\n' "$f" >&2
  done
  exit 1
fi
