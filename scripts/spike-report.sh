#!/usr/bin/env bash
#
# spike-report — plain-text summary of a spike ledger.

set -euo pipefail

ledger="${1:-spikes/s1/ledger.jsonl}"

if [[ ! -f "$ledger" ]]; then
  printf 'spike-report: ledger not found: %s\n' "$ledger" >&2
  exit 1
fi

# Column header arrays; also seed max-width computation.
labels=("label")
models=("model")
walls=("wall_seconds")
ins=("input_tokens")
outs=("output_tokens")
caches=("cache_read_input_tokens")
costs=("cost_usd")
five_hours=("five_hour")
ratios=("usd_per_pt")
statuses=("status")

n_ok=0
n_limit=0
n_fail=0
n_no_window=0
total_wall=0
total_in=0
total_out=0
total_cache=0
cost_parts=()
fh_parts=()
# The ratio's numerator is not the cost column's total. Most rows in this ledger
# predate window polling, so dividing every row's cost by the points only some
# of them reported inflates the answer several-fold. Only rows carrying both
# halves may contribute to the ratio.
ratio_cost_parts=()

if [[ -s "$ledger" ]]; then
  while IFS=$'\t' read -r lbl mdl wl it ot ct cost fh ratio st; do
    labels+=("$lbl")
    models+=("$mdl")
    walls+=("$wl")
    ins+=("$it")
    outs+=("$ot")
    caches+=("$ct")
    costs+=("$cost")
    five_hours+=("$fh")
    ratios+=("$ratio")
    statuses+=("$st")

    case "$st" in
      ok)    n_ok=$(( n_ok + 1 )) ;;
      LIMIT) n_limit=$(( n_limit + 1 )) ;;
      *)     n_fail=$(( n_fail + 1 )) ;;
    esac

    total_wall=$(( total_wall + wl ))
    if [[ "$it" != "-" ]]; then total_in=$(( total_in + it )); fi
    if [[ "$ot" != "-" ]]; then total_out=$(( total_out + ot )); fi
    if [[ "$ct" != "-" ]]; then total_cache=$(( total_cache + ct )); fi
    if [[ "$cost" != "-" ]]; then cost_parts+=("$cost"); fi
    if [[ "$fh" != "-" ]]; then
      fh_parts+=("$fh")
      if [[ "$cost" != "-" ]]; then ratio_cost_parts+=("$cost"); fi
    else
      n_no_window=$(( n_no_window + 1 ))
    fi
  done < <(jq -r '
    def status:
      if .api_error_status == 429
         or ((.stop_reason // "") | test("rate_limit"))
         or ((.subtype // "") | test("rate_limit"))
      then "LIMIT"
      elif .exit_code == 0 and .is_error == false
      then "ok"
      else "fail"
      end;

    def tok: if . == null then "-" else tostring end;

    # Format a positive number to exactly three decimal places.
    def fmt3:
      . * 1000 | round as $r |
      ($r | tostring) as $s |
      if ($s | length) <= 3
      then "0." + (("000" + $s)[-3:])
      else $s[:-3] + "." + $s[-3:]
      end;

    .total_cost_usd as $cost |
    .window_delta.five_hour as $fh |

    [
      .label,
      .model,
      (.wall_seconds | tostring),
      (.usage.input_tokens | tok),
      (.usage.output_tokens | tok),
      (.usage.cache_read_input_tokens | tok),
      ($cost | tok),
      ($fh | tok),
      (if $cost == null or $fh == null or $fh == 0
       then "-"
       else ($cost / $fh | fmt3)
       end),
      status
    ] | join("\t")
  ' "$ledger")
fi

# Maximum string length across all arguments.
max_len() {
  local max=0
  local s
  for s in "$@"; do
    if [[ ${#s} -gt $max ]]; then max=${#s}; fi
  done
  printf '%s\n' "$max"
}

# Sum float columns via jq; empty arrays yield "0".
if [[ ${#cost_parts[@]} -gt 0 ]]; then
  total_cost=$(printf '%s\n' "${cost_parts[@]}" | \
    jq -Rrs '[split("\n")[] | select(. != "") | tonumber] | add // 0
             | . * 1e8 | round / 1e8 | tostring')
else
  total_cost="0"
fi

if [[ ${#fh_parts[@]} -gt 0 ]]; then
  total_fh=$(printf '%s\n' "${fh_parts[@]}" | \
    jq -Rrs '[split("\n")[] | select(. != "") | tonumber] | add // 0
             | . * 1e8 | round / 1e8 | tostring')
else
  total_fh="0"
fi

if [[ ${#ratio_cost_parts[@]} -gt 0 ]]; then
  ratio_cost=$(printf '%s\n' "${ratio_cost_parts[@]}" | \
    jq -Rrs '[split("\n")[] | select(. != "") | tonumber] | add // 0
             | . * 1e8 | round / 1e8 | tostring')
else
  ratio_cost="0"
fi

total_ratio=$(jq -rn --arg cost "$ratio_cost" --arg fh "$total_fh" '
  def fmt3:
    . * 1000 | round as $r |
    ($r | tostring) as $s |
    if ($s | length) <= 3
    then "0." + (("000" + $s)[-3:])
    else $s[:-3] + "." + $s[-3:]
    end;
  ($cost | tonumber) as $c |
  ($fh | tonumber) as $f |
  if $f == 0 then "-" else ($c / $f | fmt3) end')

w_label=$(max_len "${labels[@]}" "TOTAL")
w_model=$(max_len "${models[@]}")
w_wall=$(max_len "${walls[@]}" "$total_wall")
w_in=$(max_len "${ins[@]}" "$total_in")
w_out=$(max_len "${outs[@]}" "$total_out")
w_cache=$(max_len "${caches[@]}" "$total_cache")
w_cost=$(max_len "${costs[@]}" "$total_cost")
w_fh=$(max_len "${five_hours[@]}" "$total_fh")
w_ratio=$(max_len "${ratios[@]}" "$total_ratio")
w_status=$(max_len "${statuses[@]}")

# Print header and all data rows.
for (( i = 0; i < ${#labels[@]}; i++ )); do
  printf '%-*s  %-*s  %*s  %*s  %*s  %*s  %*s  %*s  %*s  %-*s\n' \
    "$w_label"  "${labels[$i]}" \
    "$w_model"  "${models[$i]}" \
    "$w_wall"   "${walls[$i]}" \
    "$w_in"     "${ins[$i]}" \
    "$w_out"    "${outs[$i]}" \
    "$w_cache"  "${caches[$i]}" \
    "$w_cost"   "${costs[$i]}" \
    "$w_fh"     "${five_hours[$i]}" \
    "$w_ratio"  "${ratios[$i]}" \
    "$w_status" "${statuses[$i]}"
done

# Totals row.
printf '%-*s  %-*s  %*s  %*s  %*s  %*s  %*s  %*s  %*s  %-*s\n' \
  "$w_label"  "TOTAL" \
  "$w_model"  "" \
  "$w_wall"   "$total_wall" \
  "$w_in"     "$total_in" \
  "$w_out"    "$total_out" \
  "$w_cache"  "$total_cache" \
  "$w_cost"   "$total_cost" \
  "$w_fh"     "$total_fh" \
  "$w_ratio"  "$total_ratio" \
  "$w_status" ""

# Status counts; no_window = rows where five_hour could not be read.
printf '\nok=%d  LIMIT=%d  fail=%d  no_window=%d\n' \
  "$n_ok" "$n_limit" "$n_fail" "$n_no_window"
