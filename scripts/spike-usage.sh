#!/usr/bin/env bash
set -euo pipefail

if [[ $# -eq 0 ]]; then
  echo "spike-usage: transcript path required" >&2
  exit 1
fi

transcript="$1"

if [[ ! -f "$transcript" ]]; then
  echo "spike-usage: file not found: $transcript" >&2
  exit 1
fi

jq -n --slurpfile lines "$transcript" '
  ($lines | map(select(.timestamp != null) | .timestamp) | sort) as $timestamps |
  ($lines | map(select(.type == "assistant"))) as $assistant |
  (if ($timestamps | length) >= 2 then
    ( ($timestamps[-1] | gsub("\\.[0-9]+Z$";"Z") | fromdateiso8601)
    - ($timestamps[0]  | gsub("\\.[0-9]+Z$";"Z") | fromdateiso8601) )
  else 0 end) as $wall_seconds |
  {
    input_tokens:                  ($assistant | map(.message.usage.input_tokens                  // 0) | add // 0),
    output_tokens:                 ($assistant | map(.message.usage.output_tokens                 // 0) | add // 0),
    cache_creation_input_tokens:   ($assistant | map(.message.usage.cache_creation_input_tokens   // 0) | add // 0),
    cache_read_input_tokens:       ($assistant | map(.message.usage.cache_read_input_tokens       // 0) | add // 0),
    assistant_turns:               ($assistant | length),
    tool_calls:                    ($assistant | map(.message.content // [] | map(select(.type == "tool_use")) | length) | add // 0),
    wall_seconds:                  $wall_seconds
  }
'
