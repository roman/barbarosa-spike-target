#!/usr/bin/env bash
#
# spike-weekly — pair the rate windows with what the ledger has spent, over time.
#
# The seven-day window is the limit this account actually runs into, and it is
# the one nothing can measure a job against: five measured runs moved it by one
# point between them, so a single job carries no signal at all. What does carry
# signal is accumulation. Append a row whenever convenient, and the difference
# between any two rows gives notional dollars spent against points of window
# consumed.
#
# Differences rather than absolutes, because the alternative needs the window's
# start instant and every run inside it, and a laptop that was asleep for some
# of the week cannot supply either. `cost_usd_total` is cumulative over the
# whole ledger for that reason: subtracting two rows is correct even when the
# rows either side of a gap are missing.
#
# The figure it produces is an upper bound on what a job costs the week. Every
# other session on the subscription moves the window too and appears in no
# ledger, so unattributed usage inflates the dollars-per-point estimate rather
# than deflating it. For a governor deciding whether to dispatch, erring toward
# "jobs are expensive" is the safe direction.

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: spike-weekly --out FILE [--ledger FILE]

Appends one JSON row pairing the current rate windows with the ledger's
cumulative notional spend, and prints a human summary on stderr.

Required:
  --out       JSONL file to append to. Its directory must exist. Unlike a
              probe file this is meant to be appended to over days.

Optional:
  --ledger    Ledger to total (default: <out-dir>/../ledger.jsonl, falling
              back to $PWD/spikes/s1/ledger.jsonl).

The row carries `cost_usd_total`, a running total over every ledger row rather
than a windowed one. Two rows subtracted give the spend and the window movement
between them, which is the measurement; an absolute total on its own is not.

Exit status is non-zero when the window could not be read. The row is still
appended, carrying the ledger figures and the error, so a gap in the window
series does not become a gap in the spend series.
EOF
}

die() {
  echo "spike-weekly: $1" >&2
  exit 2
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
window_poller="${SPIKE_WINDOW:-$script_dir/spike-window.sh}"

out=""
ledger=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) out="${2:-}"; shift 2 ;;
    --ledger) ledger="${2:-}"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

[[ -n $out ]] || die "--out is required"

out_dir=$(dirname "$out")
[[ -d $out_dir ]] || die "directory does not exist: $out_dir"

if [[ -z $ledger ]]; then
  if [[ -f "$out_dir/ledger.jsonl" ]]; then
    ledger="$out_dir/ledger.jsonl"
  else
    ledger="$PWD/spikes/s1/ledger.jsonl"
  fi
fi

command -v jq >/dev/null || die "jq not found on PATH"

polled_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# A missing ledger is reported as zero rows rather than refused. The first row
# of a series is worth having before any run exists, since it is the baseline
# every later difference is taken against.
ledger_error=""
if [[ -f $ledger ]]; then
  # Concurrent runs append under flock, but a reader can still arrive mid-write
  # and see a partial last line. That has to fail loudly: a total silently short
  # by one run is indistinguishable from a run that cost nothing, and this
  # series exists to be differenced.
  if ! ledger_totals=$(jq -s '{
      rows: length,
      cost_usd_total: (map(.total_cost_usd // 0) | add // 0)
    }' "$ledger" 2>/dev/null); then
    ledger_error="ledger did not parse: $ledger"
    ledger_totals='{"rows": null, "cost_usd_total": null}'
  fi
else
  # Zero rather than an error: the first row of a series is worth having before
  # any run exists, since every later difference is taken against it.
  ledger_totals='{"rows": 0, "cost_usd_total": 0}'
fi

snapshot=""
window_error=""
if ! snapshot=$(bash "$window_poller" 2>/dev/null); then
  window_error="window poll failed"
fi
jq -e 'type == "object"' <<<"${snapshot:-}" >/dev/null 2>&1 || {
  window_error="${window_error:-window poll produced no snapshot}"
  snapshot='{}'
}
[[ -z $(jq -r '.error // empty' <<<"$snapshot") ]] ||
  window_error=$(jq -r '.error' <<<"$snapshot")

row=$(jq -n -c \
  --arg polled_at "$polled_at" \
  --arg window_error "$window_error" \
  --arg ledger_error "$ledger_error" \
  --arg ledger_path "$ledger" \
  --argjson snapshot "$snapshot" \
  --argjson totals "$ledger_totals" \
  '{
     polled_at: $polled_at,
     window_error: (if $window_error == "" then null else $window_error end),
     ledger_error: (if $ledger_error == "" then null else $ledger_error end),
     five_hour: $snapshot.five_hour,
     seven_day: $snapshot.seven_day,
     ledger_path: $ledger_path,
     rows: $totals.rows,
     cost_usd_total: $totals.cost_usd_total
   }')

printf '%s\n' "$row" >>"$out"

jq -r '"spike-weekly: \(.polled_at) seven_day=\(.seven_day.utilization // "-")% five_hour=\(.five_hour.utilization // "-")% rows=\(.rows) spent=$\(.cost_usd_total | .*1000 | round / 1000)"' <<<"$row" >&2

[[ -z $window_error ]] || { echo "spike-weekly: $window_error" >&2; exit 1; }
