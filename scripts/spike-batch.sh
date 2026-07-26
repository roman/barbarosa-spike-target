#!/usr/bin/env bash
#
# spike-batch — run one task under several labels at once.
#
# A1 asks whether the token's shared rate window caps parallelism ahead of the
# worker count. The obvious evidence, a 429 landing in a row, is the wrong
# thing to wait for: measured runs are 99% API-bound and Claude Code retries a
# rejection internally, so a fully throttled batch can finish clean. A throttle
# shows up as time, in API milliseconds per turn, against the same task run
# alone. That comparison is what this reports.

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: spike-batch --task-file F --model M --permission-mode P
                   --count N --label-prefix PREFIX [--out-dir DIR]

Warms one worker VM per label, then launches N runs of the same task at once
and reports what they cost, whether they overlapped, and how their API time per
turn compares with runs of the same task recorded earlier.

Required:
  --label-prefix     Labels become PREFIX-1 … PREFIX-N, one VM and one branch
                     each.
  --count            How many to run at once, 2 to 4. Each worker asks 4GiB.
  --task-file        Prompt file, committed, given as a repository path.
  --model            Model to run.
  --permission-mode  Passed through to claude in each guest.
  --max-budget-usd   Ceiling on what each run may spend, passed through.

Optional:
  --out-dir          Host spike directory (default: $PWD/spikes/s1).

Running one task N ways rather than N tasks keeps the work identical, so a
difference between the runs is the shared window rather than the task.
EOF
}

die() {
  echo "spike-batch: $1" >&2
  exit 2
}

label_prefix="" count="" task_file="" model="" permission_mode="" max_budget_usd=""
out_dir="$PWD/spikes/s1"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --label-prefix) label_prefix="${2:-}"; shift 2 ;;
    --count) count="${2:-}"; shift 2 ;;
    --task-file) task_file="${2:-}"; shift 2 ;;
    --model) model="${2:-}"; shift 2 ;;
    --permission-mode) permission_mode="${2:-}"; shift 2 ;;
    --max-budget-usd) max_budget_usd="${2:-}"; shift 2 ;;
    --out-dir) out_dir="${2:-}"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

[[ -n $label_prefix ]] || { usage >&2; die "--label-prefix is required"; }
[[ -n $count ]] || { usage >&2; die "--count is required"; }
[[ -n $task_file ]] || { usage >&2; die "--task-file is required"; }
[[ -n $model ]] || { usage >&2; die "--model is required"; }
[[ -n $permission_mode ]] || { usage >&2; die "--permission-mode is required"; }
[[ -n $max_budget_usd ]] || { usage >&2; die "--max-budget-usd is required"; }

[[ $count =~ ^[0-9]+$ ]] || die "--count must be a number"
# One run cannot answer a question about concurrency.
[[ $count -ge 2 ]] || die "--count must be at least 2"
# Each worker asks 4GiB, and a host that starts swapping produces failures at
# assorted points and an overlap figure drawn from whichever runs survived.
[[ $count -le 4 ]] || die "--count above 4 exceeds what one host runs without swapping"
[[ $label_prefix =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] ||
  die "--label-prefix must match [A-Za-z0-9][A-Za-z0-9-]*"

project_root="$(git rev-parse --show-toplevel)"
out_dir="$(realpath -m "$out_dir")"
log_dir="$out_dir/batch/$label_prefix"

labels=()
for i in $(seq 1 "$count"); do labels+=("$label_prefix-$i"); done

# Checked before anything launches, so a name collision does not surface as
# most of a batch succeeding.
for label in "${labels[@]}"; do
  if git -C "$project_root" show-ref --verify --quiet "refs/heads/spike/$label"; then
    die "branch 'spike/$label' already exists; pick another --label-prefix"
  fi
done

mkdir -p "$log_dir"

run_sandbox() {
  nix run "$project_root#spike-sandbox" -- \
    --label "$1" --task-file "$task_file" --model "$model" \
    --permission-mode "$permission_mode" --max-budget-usd "$max_budget_usd" \
    --out-dir "$out_dir" "${@:2}"
}

# Serial on purpose. Concurrent first-time starts race to build the image, to
# create Lima's shared ssh key, and to evaluate nixpkgs on 2 vCPU guests, which
# staggers the launch by an amount nothing records.
echo ">>> Warming ${#labels[@]} workers"
for label in "${labels[@]}"; do
  run_sandbox "$label" --warm >"$log_dir/$label.warm.log" 2>&1 ||
    die "warming $label failed; see $log_dir/$label.warm.log"
done

pids=()
cleanup() {
  echo >&2
  echo "spike-batch: interrupted — stopping ${#pids[@]} run(s)" >&2
  kill "${pids[@]}" 2>/dev/null || true
  echo "spike-batch: sessions inside the workers may still be running." >&2
  echo "             check with: limactl list" >&2
  exit 130
}
trap cleanup INT TERM

batch_start="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo ">>> Launching ${#labels[@]} runs of $task_file"
for label in "${labels[@]}"; do
  run_sandbox "$label" >"$log_dir/$label.log" 2>&1 &
  pids+=($!)
  echo "    $label -> pid $!"
done

failed=0
for i in "${!labels[@]}"; do
  if wait "${pids[$i]}"; then
    echo ">>> ${labels[$i]} finished"
  else
    failed=$((failed + 1))
    echo ">>> ${labels[$i]} finished non-zero (see $log_dir/${labels[$i]}.log)" >&2
  fi
done
trap - INT TERM

echo
echo ">>> Batch $label_prefix"

# The report must not be able to take down the exit status: the per-run results
# above are the primary outcome, and a row this cannot parse is a reporting
# problem rather than a batch failure.
if [[ -f "$out_dir/ledger.jsonl" ]]; then
  jq -s -r \
    --argjson labels "$(printf '%s\n' "${labels[@]}" | jq -R . | jq -s .)" \
    --arg since "$batch_start" \
    --arg task "$task_file" \
    --argjson expected "$count" '
    # Every row gets its interval, then a solo flag decided by whether any
    # other recorded run was live at the same time. Naming cannot establish
    # that: a run from an earlier batch shares this task file and sits outside
    # the labels of this batch while having been anything but solo.
    # Output tokens are read from modelUsage rather than the top-level usage,
    # which a run stopped by its spend ceiling reports as all zeros while
    # modelUsage still carries the real figures. Filtering on the zeroed field
    # dropped those runs out of the batch entirely, so a stopped run went
    # uncounted instead of reported.
    [ .[]
      | select(.started_at and .wall_seconds)
      | . + {_out: ([ (.model_usage // {}) | to_entries[] | .value.outputTokens ] | add // 0)}
      | . + {_s: (.started_at | fromdateiso8601)}
      | . + {_e: (._s + .wall_seconds)} ] as $all
    | [ $all[] as $r
        | $r + {_solo: ([ $all[]
                          | select(.session_id != $r.session_id and ._s < $r._e and $r._s < ._e) ]
                        | length == 0)} ] as $tagged
    # Membership rather than a prefix test, so PREFIX-1 does not also collect
    # PREFIX-10, and the timestamp keeps an earlier batch reusing these labels
    # out of the arithmetic.
    | [ $tagged[] | select((.label as $l | $labels | index($l)) and .started_at >= $since) ] as $rows
    | [ $tagged[] | select(.task_file | endswith($task))
                  | select((.label as $l | $labels | index($l)) | not) ] as $prior
    | [ $prior[] | select(._solo and ._out > 0 and .raw.duration_api_ms) ] as $solo
    # Milliseconds per output token rather than per turn: num_turns undercounts
    # badly on a run that errored, and output tokens are what a runaway spends.
    | (($rows | length) as $n
       | if $n == 0 then "no rows recorded for this batch"
       else
         [ "recorded \($n) of \($expected) runs",
           "rate-limited (api_error_status 429): \($rows | map(select(.api_error_status == 429)) | length)",
           "errored: \($rows | map(select(.is_error == true)) | length)",
           "stopped by spend ceiling: \($rows | map(select(.subtype == "error_max_budget_usd")) | length)",
           ( $rows | map("  \(.label): \(if ._out > 0 and .raw.duration_api_ms then "\((.raw.duration_api_ms / ._out * 100 | round) / 100) api-ms per output token, \(._out) output tokens" else "no rate (\(._out) output tokens)" end)\(if .subtype == "error_max_budget_usd" then "  [hit $\(.max_budget_usd) ceiling at $\(.total_cost_usd)]" else "" end)")
                   | join("\n") ),
           ( if ($solo | length) > 0
             then "solo baseline for this task: \($solo | map(.raw.duration_api_ms / ._out) | add / length * 100 | round / 100) api-ms per output token over \($solo | length) run(s) that overlapped nothing"
             else "no solo run of this task recorded\(if ($prior | length) > 0 then " (\($prior | length) earlier run(s) exist but each overlapped another, so none is a baseline)" else "" end); without one the numbers above have nothing to be slower than" end ),
           ( if $n < 2
             then "FEWER THAN 2 RUNS RECORDED — nothing here speaks to A1"
             elif ($rows | map(._e) | min) > ($rows | map(._s) | max)
             then "all \($n) runs overlapped for \((($rows | map(._e) | min) - ($rows | map(._s) | max)))s"
             else "NO COMMON OVERLAP — they ran in sequence, so this says nothing about A1" end )
         ] | join("\n")
       end)' "$out_dir/ledger.jsonl" || echo "(report failed; rows are in $out_dir/ledger.jsonl)"
else
  echo "(no ledger at $out_dir/ledger.jsonl)"
fi

[[ $failed -eq 0 ]] || exit 1
