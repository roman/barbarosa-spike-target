#!/usr/bin/env bash
#
# spike-run — capture what one headless `claude -p` task costs.
#
# The ledger row embeds the result JSON verbatim under `raw`. Field names in
# `claude -p --output-format json` are not documented as stable, so an
# extractor that guesses wrong has to be fixable after the fact — re-running is
# paid for out of the same allowance the spike is trying to measure.

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: spike-run --label L --task-file F --repo D --model M --permission-mode P
                 [--out-dir DIR]

Runs one headless `claude -p` task and appends a row to the spike ledger.

Required:
  --label            Ledger label for this run (e.g. s1-01).
  --task-file        File holding the prompt.
  --repo             Working directory for the run. Use a throwaway clone: an
                     unsupervised session may leave it in any state.
  --model            Model to run (e.g. sonnet, opus). Burn is uninterpretable
                     without it, so it is stated rather than inherited from
                     config.
  --permission-mode  acceptEdits | auto | bypassPermissions | manual | dontAsk
                     | plan. A session that cannot run commands does less work
                     and under-reports burn, so the trust posture is stated per
                     run.
  --max-budget-usd   Ceiling on what one run may spend, in the notional dollars
                     the CLI computes whether or not anything is billed. Stated
                     per run because a session that hit its ceiling was cut
                     short, and its row cannot be read as the cost of finishing
                     the task. Two observed runs spent 40% of a rate window
                     between them emitting nothing but deliberation.

Optional:
  --out-dir          Spike directory (default: $PWD/spikes/s1). Writes
                     <out-dir>/ledger.jsonl and <out-dir>/runs/<run-id>/.
EOF
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() {
  echo "spike-run: $1" >&2
  exit 2
}

# Resolved rather than assumed adjacent: spike-run is also installed as its own
# store path, where the poller is a separate derivation rather than a file
# sitting beside this one.
window_poller="${SPIKE_WINDOW:-$script_dir/spike-window.sh}"

# The rate window is not denominated in dollars on this plan, so what a job
# takes from it can only be read in the window's own units, either side of the
# run. A poll that fails records its failure and leaves the run alone: the run
# spends allowance that no retry gives back, and a missing reading is a gap in
# the calibration rather than a reason to skip the work.
poll_window() {
  local snapshot="" stderr_file
  stderr_file=$(mktemp)
  snapshot=$(bash "$window_poller" 2>"$stderr_file") || true
  if jq -e 'type == "object"' <<<"$snapshot" >/dev/null 2>&1; then
    printf '%s' "$snapshot"
  else
    # Carrying the poller's own diagnostics, without which a worker holding no
    # token and a worker holding no route to the API fail identically.
    jq -n -c --arg error "spike-window produced no snapshot" \
      --rawfile stderr "$stderr_file" '{error: $error, stderr: $stderr}'
  fi
  rm -f "$stderr_file"
}

# Reports whether a variable was set without echoing its value: the auth
# variables below are secrets, and their presence is the whole signal.
presence() {
  if [[ -n ${1:-} ]]; then echo set; else echo unset; fi
}

label=""
task_file=""
repo=""
model=""
permission_mode=""
max_budget_usd=""
out_dir="$PWD/spikes/s1"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --label) label="${2:-}"; shift 2 ;;
    --task-file) task_file="${2:-}"; shift 2 ;;
    --repo) repo="${2:-}"; shift 2 ;;
    --model) model="${2:-}"; shift 2 ;;
    --permission-mode) permission_mode="${2:-}"; shift 2 ;;
    --max-budget-usd) max_budget_usd="${2:-}"; shift 2 ;;
    --out-dir) out_dir="${2:-}"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

[[ -n $label ]] || { usage >&2; die "--label is required"; }
[[ -n $task_file ]] || { usage >&2; die "--task-file is required"; }
[[ -n $repo ]] || { usage >&2; die "--repo is required"; }
[[ -n $model ]] || { usage >&2; die "--model is required"; }
[[ -n $permission_mode ]] || { usage >&2; die "--permission-mode is required"; }
[[ -n $max_budget_usd ]] || { usage >&2; die "--max-budget-usd is required"; }
[[ $max_budget_usd =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "--max-budget-usd must be a number, got: $max_budget_usd"

[[ -f $task_file ]] || die "task file not found: $task_file"
# An empty prompt makes `claude --print ""` fall through to reading stdin,
# which hangs a hands-off run series with nothing to show for it.
[[ -s $task_file ]] || die "task file is empty: $task_file"
[[ -d $repo ]] || die "repo directory not found: $repo"
command -v claude >/dev/null || die "claude not found on PATH"

task_file=$(realpath "$task_file")
repo=$(realpath "$repo")
out_dir=$(realpath -m "$out_dir")

# An unsupervised session pointed at the tree holding the ledger can rewrite
# the ledger, or this script, while the run is in flight.
case "$out_dir/" in
  "$repo"/*) die "--repo contains the spike output directory; use a throwaway clone" ;;
esac

claude_home="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
claude_version=$(claude --version)

# Settings and the global CLAUDE.md are injected into every run's system
# prompt, so editing them moves the input-token floor. Rows taken under
# different digests are not comparable, and the digest is the only way to tell.
# Neither file need exist: a fresh worker has no ~/.claude at all, and the
# digest of empty input is the honest answer for a pristine config. The
# grouping is load-bearing — without it cat's exit status reaches errexit
# through pipefail and kills the run before it prints anything.
config_digest=$( { cat "$claude_home/CLAUDE.md" "$claude_home/settings.json" 2>/dev/null || true; } | sha256sum | cut -d' ' -f1)
task_digest=$(sha256sum "$task_file" | cut -d' ' -f1)

# Any of these silently reroutes the run off the Max subscription. Such a run
# bills real money, never trips the shared window, and is indistinguishable
# from a Max run in the result JSON.
anthropic_api_key=$(presence "${ANTHROPIC_API_KEY:-}")
anthropic_auth_token=$(presence "${ANTHROPIC_AUTH_TOKEN:-}")
use_bedrock="${CLAUDE_CODE_USE_BEDROCK:-unset}"
use_vertex="${CLAUDE_CODE_USE_VERTEX:-unset}"

# The watchdog retries past a rate-limit rejection, which burns through the
# window and hides the exact response S2 needs to read. Record what the
# environment supplied, then run without it.
retry_watchdog_inherited="${CLAUDE_CODE_RETRY_WATCHDOG:-unset}"
unset CLAUDE_CODE_RETRY_WATCHDOG

session_id=$(uuidgen)
started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
run_dir="$out_dir/runs/${started_at//:/-}-$session_id"
mkdir -p "$run_dir"

echo "spike-run: $label -> $run_dir" >&2

window_before=$(poll_window)

start_epoch=$(date +%s)
exit_code=0
(
  cd "$repo"
  claude --print "$(< "$task_file")" \
    --output-format json \
    --session-id "$session_id" \
    --model "$model" \
    --permission-mode "$permission_mode" \
    --max-budget-usd "$max_budget_usd"
) </dev/null >"$run_dir/result.json" 2>"$run_dir/stderr.log" || exit_code=$?
end_epoch=$(date +%s)

window_after=$(poll_window)

window_delta=$(jq -n -c \
  --argjson before "$window_before" \
  --argjson after "$window_after" '
  # A window that reset between the two polls makes the difference a fiction:
  # the reading restarts near zero and the run appears to have handed tokens
  # back. Gated on the reset instant holding still rather than on the sign, so
  # a small run that straddles a boundary is not read as valid either.
  #
  # Compared with a tolerance because the endpoint stamps resets_at per
  # request, to the microsecond: two polls of one unmoved window report times
  # a fraction of a second apart. A genuine reset moves it by five hours.
  # Anything unparseable yields null, so a changed timestamp format costs the
  # deltas rather than the run.
  def epoch($t):
    if ($t | type) != "string" then null
    else try ($t | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601) catch null
    end;
  # Every branch is guarded down to a type rather than a truthiness, because a
  # window reported as something other than an object makes `.resets_at` an
  # uncaught error, and an uncaught error here costs the whole ledger row for a
  # run whose allowance is already spent.
  def taken($window):
    $before[$window] as $b
    | $after[$window] as $a
    | if ($b | type) != "object" or ($a | type) != "object" then null
      else
        epoch($b.resets_at) as $b_at
        | epoch($a.resets_at) as $a_at
        | if $b_at == null or $a_at == null then null
          elif (($a_at - $b_at) | if . < 0 then -. else . end) > 120 then null
          elif ($b.utilization | type) != "number"
               or ($a.utilization | type) != "number" then null
          else ($a.utilization - $b.utilization)
          end
      end;
  {five_hour: taken("five_hour"), seven_day: taken("seven_day")}') ||
  window_delta='{"five_hour": null, "seven_day": null}'

# Located by session id rather than by deriving the directory name from the
# repo path: that cwd-to-directory encoding is undocumented and version-local.
# The path is recorded so a missing transcript reads as missing rather than as
# an empty one, which S5 would otherwise inherit as a silent zero.
transcript_lines=0
transcript=$(find "$claude_home/projects" -maxdepth 2 -name "$session_id.jsonl" -print -quit 2>/dev/null || true)
if [[ -n $transcript ]]; then
  cp "$transcript" "$run_dir/transcript.jsonl"
  transcript_lines=$(wc -l <"$run_dir/transcript.jsonl")
fi

# Anything that is not a JSON object gets wrapped, so the extractions below
# cannot fail and drop the row from the ledger entirely.
if jq -e 'type == "object"' "$run_dir/result.json" >/dev/null 2>&1; then
  raw=$(jq -c . "$run_dir/result.json")
else
  raw=$(jq -Rs '{unparsed: .}' <"$run_dir/result.json")
fi

jq -n -c \
  --arg label "$label" \
  --arg started_at "$started_at" \
  --arg session_id "$session_id" \
  --arg repo "$repo" \
  --arg task_file "$task_file" \
  --arg task_digest "$task_digest" \
  --arg model "$model" \
  --arg permission_mode "$permission_mode" \
  --argjson max_budget_usd "$max_budget_usd" \
  --arg claude_version "$claude_version" \
  --arg config_digest "$config_digest" \
  --arg anthropic_api_key "$anthropic_api_key" \
  --arg anthropic_auth_token "$anthropic_auth_token" \
  --arg use_bedrock "$use_bedrock" \
  --arg use_vertex "$use_vertex" \
  --arg retry_watchdog_inherited "$retry_watchdog_inherited" \
  --arg run_dir "$run_dir" \
  --arg transcript "$transcript" \
  --argjson exit_code "$exit_code" \
  --argjson wall_seconds "$((end_epoch - start_epoch))" \
  --argjson transcript_lines "$transcript_lines" \
  --argjson window_before "$window_before" \
  --argjson window_after "$window_after" \
  --argjson window_delta "$window_delta" \
  --argjson raw "$raw" \
  '{
     label: $label,
     started_at: $started_at,
     session_id: $session_id,
     repo: $repo,
     task_file: $task_file,
     task_digest: $task_digest,
     model: $model,
     permission_mode: $permission_mode,
     max_budget_usd: $max_budget_usd,
     claude_version: $claude_version,
     config_digest: $config_digest,
     env: {
       ANTHROPIC_API_KEY: $anthropic_api_key,
       ANTHROPIC_AUTH_TOKEN: $anthropic_auth_token,
       CLAUDE_CODE_USE_BEDROCK: $use_bedrock,
       CLAUDE_CODE_USE_VERTEX: $use_vertex,
       CLAUDE_CODE_RETRY_WATCHDOG: $retry_watchdog_inherited
     },
     run_dir: $run_dir,
     transcript_path: $transcript,
     transcript_lines: $transcript_lines,
     exit_code: $exit_code,
     wall_seconds: $wall_seconds,
     is_error: $raw.is_error,
     subtype: $raw.subtype,
     stop_reason: $raw.stop_reason,
     terminal_reason: $raw.terminal_reason,
     api_error_status: $raw.api_error_status,
     num_turns: $raw.num_turns,
     usage: $raw.usage,
     model_usage: $raw.modelUsage,
     total_cost_usd: $raw.total_cost_usd,
     window_before: $window_before,
     window_after: $window_after,
     window_delta: $window_delta,
     raw: $raw
   }' >"$run_dir/row.json"

# Rows are multi-kilobyte, so a bare `>>` interleaves under concurrent runs and
# corrupts the ledger — which is precisely the experiment A1 calls for. Every
# row also survives in its own run directory, so a damaged ledger is rebuildable.
flock "$out_dir/.ledger.lock" cat "$run_dir/row.json" >>"$out_dir/ledger.jsonl"

jq -c '{label, exit_code, is_error, subtype, wall_seconds, transcript_lines, usage, window_delta}' "$run_dir/row.json" >&2

exit "$exit_code"
