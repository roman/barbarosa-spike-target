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
statuses=("status")

n_ok=0
n_limit=0
n_fail=0
total_wall=0
total_in=0
total_out=0
total_cache=0

if [[ -s "$ledger" ]]; then
  while IFS=$'\t' read -r lbl mdl wl it ot ct st; do
    labels+=("$lbl")
    models+=("$mdl")
    walls+=("$wl")
    ins+=("$it")
    outs+=("$ot")
    caches+=("$ct")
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

    [
      .label,
      .model,
      (.wall_seconds | tostring),
      (.usage.input_tokens | tok),
      (.usage.output_tokens | tok),
      (.usage.cache_read_input_tokens | tok),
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

w_label=$(max_len "${labels[@]}" "TOTAL")
w_model=$(max_len "${models[@]}")
w_wall=$(max_len "${walls[@]}" "$total_wall")
w_in=$(max_len "${ins[@]}" "$total_in")
w_out=$(max_len "${outs[@]}" "$total_out")
w_cache=$(max_len "${caches[@]}" "$total_cache")
w_status=$(max_len "${statuses[@]}")

# Print header and all data rows.
for (( i = 0; i < ${#labels[@]}; i++ )); do
  printf '%-*s  %-*s  %*s  %*s  %*s  %*s  %-*s\n' \
    "$w_label"  "${labels[$i]}" \
    "$w_model"  "${models[$i]}" \
    "$w_wall"   "${walls[$i]}" \
    "$w_in"     "${ins[$i]}" \
    "$w_out"    "${outs[$i]}" \
    "$w_cache"  "${caches[$i]}" \
    "$w_status" "${statuses[$i]}"
done

# Totals row.
printf '%-*s  %-*s  %*s  %*s  %*s  %*s  %-*s\n' \
  "$w_label"  "TOTAL" \
  "$w_model"  "" \
  "$w_wall"   "$total_wall" \
  "$w_in"     "$total_in" \
  "$w_out"    "$total_out" \
  "$w_cache"  "$total_cache" \
  "$w_status" ""

# Status counts.
printf '\nok=%d  LIMIT=%d  fail=%d\n' "$n_ok" "$n_limit" "$n_fail"
