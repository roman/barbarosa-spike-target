#!/usr/bin/env bash
#
# spike-window-cache — caching front end for spike-window.
#
# The usage endpoint rate-limits its own reading independently from the token
# window it reports on.  This script serves most callers from a local file and
# polls the endpoint only when the file is absent or older than the freshness
# bound.

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<'EOF'
Usage: spike-window-cache --cache-file F --ttl-seconds N

Prints one JSON snapshot from spike-window, served from a cache when fresh.
The snapshot is the spike-window output with one added key:

  cache: { state, age_seconds, cache_file }

state is one of: miss, hit, refreshed, stale.
age_seconds is 0 on miss and refreshed; actual age on hit and stale.
On stale, refresh_error at the top level holds the poll's error.

Required:
  --cache-file F      Path to the cache file (directory must exist).
  --ttl-seconds N     Freshness bound in whole seconds.
EOF
}

die() {
  echo "spike-window-cache: $1" >&2
  exit 2
}

# Resolved rather than assumed adjacent: this script is installed as its own
# store path, where the poller is a separate derivation rather than a file
# sitting beside it.
window_poller="${SPIKE_WINDOW:-$script_dir/spike-window.sh}"

cache_file=""
ttl_seconds=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --cache-file)
      [[ $# -gt 1 ]] || die "--cache-file requires an argument"
      cache_file="$2"
      shift 2
      ;;
    --ttl-seconds)
      [[ $# -gt 1 ]] || die "--ttl-seconds requires an argument"
      ttl_seconds="$2"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      die "unknown argument: $1"
      ;;
  esac
done

[[ -n $cache_file ]] || die "--cache-file is required"
[[ -n $ttl_seconds ]] || die "--ttl-seconds is required"

[[ $ttl_seconds =~ ^[0-9]+$ ]] || die "--ttl-seconds must be a whole number of seconds"

cache_dir="$(dirname "$cache_file")"
[[ -d $cache_dir ]] || die "directory does not exist: $cache_dir"

command -v jq >/dev/null || die "jq not found on PATH"
[[ -x $window_poller ]] || die "poller not found or not executable: $window_poller"

lock_file="${cache_file}.lock"

# Run the poller; pass stderr through; capture stdout even on failure.
run_poller() {
  local exit_status=0
  "$window_poller" || exit_status=$?
  return "$exit_status"
}

# True when a snapshot is usable: non-empty, valid JSON, and error is null.
snapshot_ok() {
  local snapshot="$1"
  [[ -n $snapshot ]] || return 1
  jq -e '.error == null' <<<"$snapshot" >/dev/null 2>&1
}

# Write a snapshot to the cache atomically via a temp file in the same dir.
write_cache() {
  local snapshot="$1" tmp
  tmp="$(mktemp "${cache_file}.XXXXXXXXXX")"
  printf '%s\n' "$snapshot" >"$tmp"
  mv "$tmp" "$cache_file"
}

# Merge cache metadata into a snapshot and print it on stdout.
emit_with_cache() {
  local state="$1" snapshot="$2" age_seconds="$3" refresh_error="${4:-}"
  if [[ -n $refresh_error ]]; then
    jq -cn \
      --argjson snap "$snapshot" \
      --arg state "$state" \
      --argjson age "$age_seconds" \
      --arg cf "$cache_file" \
      --arg re "$refresh_error" \
      '$snap + {cache: {state: $state, age_seconds: $age, cache_file: $cf}, refresh_error: $re}'
  else
    jq -cn \
      --argjson snap "$snapshot" \
      --arg state "$state" \
      --argjson age "$age_seconds" \
      --arg cf "$cache_file" \
      '$snap + {cache: {state: $state, age_seconds: $age, cache_file: $cf}}'
  fi
}

main() {
  local now mtime age cached_snapshot poll_output poll_exit refresh_error

  now="$(date +%s)"

  if [[ -f $cache_file ]]; then
    mtime="$(stat -c %Y "$cache_file")"
    age=$(( now - mtime ))
    cached_snapshot="$(cat "$cache_file")"

    if [[ $age -lt $ttl_seconds ]]; then
      emit_with_cache "hit" "$cached_snapshot" "$age"
      return 0
    fi

    # Cache is stale — try to refresh.
    poll_output=""
    poll_exit=0
    poll_output="$(run_poller)" || poll_exit=$?

    if snapshot_ok "$poll_output"; then
      write_cache "$poll_output"
      emit_with_cache "refreshed" "$poll_output" 0
      return 0
    fi

    # Refresh failed — serve the stale snapshot.
    refresh_error=""
    if [[ -n $poll_output ]]; then
      refresh_error="$(jq -r '.error // empty' <<<"$poll_output" 2>/dev/null || true)"
    fi
    [[ -n $refresh_error ]] || refresh_error="poll failed with exit code $poll_exit"
    emit_with_cache "stale" "$cached_snapshot" "$age" "$refresh_error"
    return 0
  fi

  # No cache — must poll.
  poll_output=""
  poll_exit=0
  poll_output="$(run_poller)" || poll_exit=$?

  if snapshot_ok "$poll_output"; then
    write_cache "$poll_output"
    emit_with_cache "miss" "$poll_output" 0
    return 0
  fi

  # No cache and poll failed — print the diagnosis but exit non-zero.
  if [[ -n $poll_output ]]; then
    emit_with_cache "miss" "$poll_output" 0
  fi
  return 1
}

# Hold an exclusive lock across the read-poll-write sequence.  Two concurrent
# callers poll once between them rather than twice, and neither reads a
# half-written file.  flock waits by default.
(
  flock 9
  main
) 9>"$lock_file"
