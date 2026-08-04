#!/usr/bin/env bash
#
# spike-settle — watch the rate window over time, one snapshot per poll.
#
# Two questions need a series rather than a pair of readings. Whether the
# endpoint lags the work it reports, which would make every before/after delta
# read low; and whether the window moves at all while nothing is running, which
# would mean something else on the subscription is spending it and no delta is
# attributable. Both are answered by polling with nothing running and seeing
# whether the number moves.
#
# Snapshots are appended verbatim, `raw` included, for the reason spike-run
# embeds the result JSON: the endpoint is undocumented, and a probe that kept
# only the fields it understood would have to be re-run to answer a question
# nobody had thought of yet. Nothing is derived from the series here — a
# turnover mid-probe, the size of a step, the cadence of one — because every
# row carries `resets_at` and `utilization`, and a second copy computed on the
# way past is a copy that can disagree with them.

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: spike-settle --out FILE --interval SEC --duration SEC

Writes one spike-window snapshot per poll to FILE as JSONL, and echoes each
reading to stderr as it arrives.

Required:
  --out        JSONL file to write. Its directory must exist, and the file must
               not, so that one file is one probe at one cadence.
  --interval   Seconds to wait between polls. Whole seconds, at least one.
  --duration   Seconds of probe to schedule. Whole seconds. The first poll is
               immediate, so this takes duration/interval + 1 readings — 21 for
               600 seconds at 30. Each wait begins when a poll returns rather
               than when it started, so the probe runs slightly longer than the
               duration asks for; `polled_at` on each row records what actually
               happened.

Exit status is non-zero when any poll failed, so a probe that measured nothing
does not look like a probe that measured no change.
EOF
}

die() {
  echo "spike-settle: $1" >&2
  exit 2
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
window_poller="${SPIKE_WINDOW:-$script_dir/spike-window.sh}"

out=""
interval=""
duration=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) out="${2:-}"; shift 2 ;;
    --interval) interval="${2:-}"; shift 2 ;;
    --duration) duration="${2:-}"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

[[ -n $out ]] || die "--out is required"
[[ -n $interval ]] || die "--interval is required"
[[ -n $duration ]] || die "--duration is required"

[[ $interval =~ ^[0-9]+$ ]] || die "--interval must be a whole number of seconds, got: $interval"
[[ $duration =~ ^[0-9]+$ ]] || die "--duration must be a whole number of seconds, got: $duration"

# A zero interval polls as fast as curl returns, against the account the probe
# exists to observe.
[[ $interval -ge 1 ]] || die "--interval must be at least 1 second, got: $interval"

out_dir=$(dirname "$out")
[[ -d $out_dir ]] || die "directory does not exist: $out_dir"

# Two probes at two cadences appended to one file read as a single series at
# neither cadence, and the interval is nowhere in the rows to contradict it.
[[ ! -e $out ]] || die "refusing to add to an existing probe: $out"

command -v jq >/dev/null || die "jq not found on PATH"

# Counted up front rather than by elapsed time, so the row count is a property
# of the arguments and not of how long a poll happened to take.
poll_count=$((duration / interval + 1))

# The endpoint has a rate limit of its own, separate from the token window it
# reports on, and answers 429 when polled too fast. A probe that keeps asking
# is measuring nothing and is extending the refusal that stopped it.
max_consecutive_failures=5

poller_stderr=$(mktemp)
trap 'rm -f "$poller_stderr"' EXIT

failed=0
consecutive_failures=0
polls_taken=0

for ((poll = 1; poll <= poll_count; poll++)); do
  poll_failed=""
  snapshot=$(bash "$window_poller" 2>"$poller_stderr") || poll_failed=yes
  polls_taken=$((polls_taken + 1))

  # A poller that printed nothing at all still has to leave a row, and the row
  # has to carry why. spike-window writes its reason to stderr and exits
  # before emitting anything when it cannot run at all — a missing token, a
  # missing curl, a path that resolves to nothing — and that reason is the
  # whole diagnosis. Discarding it leaves a probe that failed identically for
  # every possible cause.
  if ! jq -e 'type == "object"' <<<"${snapshot:-}" >/dev/null 2>&1; then
    reason=$(tr '\n' ' ' <"$poller_stderr" | sed 's/ *$//')
    [[ -n $reason ]] || reason="spike-window produced no snapshot and gave no reason"
    snapshot=$(jq -n -c --arg reason "$reason" '{polled_at: null, error: $reason}')
  fi

  printf '%s\n' "$snapshot" >>"$out"

  # Tab-separated and read as such: a reason like `HTTP 429` splits on a space
  # into a field the progress line reports as `HTTP` and a stray `429` that
  # shifts every column after it.
  IFS=$'\t' read -r polled_at error five seven < <(
    jq -r '[(.polled_at // "-"), (.error // "-"),
            (.five_hour.utilization // "-"), (.seven_day.utilization // "-")] | @tsv' <<<"$snapshot"
  )

  # The snapshot's own `error` decides this, not the poller's exit status: a
  # reading the arithmetic cannot trust is a failed poll however it exited.
  [[ $error == "-" ]] || poll_failed=yes

  if [[ -z $poll_failed ]]; then
    consecutive_failures=0
    printf 'spike-settle: poll %d/%d %s five=%s seven=%s\n' \
      "$poll" "$poll_count" "$polled_at" "$five" "$seven" >&2
  else
    failed=$((failed + 1))
    consecutive_failures=$((consecutive_failures + 1))
    printf 'spike-settle: poll %d/%d %s FAILED: %s\n' \
      "$poll" "$poll_count" "$polled_at" "$error" >&2
  fi

  if [[ $consecutive_failures -ge $max_consecutive_failures ]]; then
    echo "spike-settle: giving up after $consecutive_failures failed polls in a row" >&2
    break
  fi

  [[ $poll -eq $poll_count ]] || sleep "$interval"
done

if [[ $failed -gt 0 ]]; then
  echo "spike-settle: $failed of $polls_taken polls failed" >&2
  exit 1
fi

echo "spike-settle: $polls_taken polls, none failed" >&2
