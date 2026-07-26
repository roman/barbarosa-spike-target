#!/usr/bin/env bash
#
# spike-window — read how much of the subscription's rate windows is spent.
#
# The governor is admission control: it needs to know what is left before it
# dispatches, not what a task is going to cost. This reads the endpoint Claude
# Code's own statusline tooling calls, described in docs/usage-oracle.md.
#
# The endpoint is undocumented and carries a beta header, so the response is
# printed verbatim under `raw` alongside the fields extracted from it — the same
# reason spike-run embeds the result JSON. A caller archiving stdout keeps the
# evidence when the shape moves.

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: spike-window

Prints one JSON snapshot of the subscription's rate windows:

  {"polled_at", "token_source", "error", "five_hour", "seven_day", "limits", "raw"}

`error` is null on a usable reading and a string otherwise. A snapshot prints
either way, so a failed poll is recorded rather than lost; the exit status is
non-zero when `error` is set.

Credentials, in order:
  CLAUDE_CODE_OAUTH_TOKEN         what a worker is given.
  $CLAUDE_CONFIG_DIR/.credentials.json
                                  .claudeAiOauth.accessToken, what a logged-in
                                  host has.
EOF
}

die() {
  echo "spike-window: $1" >&2
  exit 2
}

url="https://api.anthropic.com/api/oauth/usage"
beta="oauth-2025-04-20"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

command -v curl >/dev/null || die "curl not found on PATH"
command -v jq >/dev/null || die "jq not found on PATH"

claude_home="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

token=""
token_source=""
if [[ -n ${CLAUDE_CODE_OAUTH_TOKEN:-} ]]; then
  token="$CLAUDE_CODE_OAUTH_TOKEN"
  token_source="CLAUDE_CODE_OAUTH_TOKEN"
elif [[ -f "$claude_home/.credentials.json" ]]; then
  token=$(jq -r '.claudeAiOauth.accessToken // empty' "$claude_home/.credentials.json" 2>/dev/null || true)
  token_source="credentials"
fi

[[ -n $token ]] ||
  die "no OAuth token: set CLAUDE_CODE_OAUTH_TOKEN, or log in so $claude_home/.credentials.json carries one"

# curl's config parser reads one directive per line, so a token carrying a
# newline splits into a line curl rejects by echoing it back — putting a
# fragment of the secret on stderr. Refused rather than transmitted; a real
# token is URL-safe base64.
[[ $token =~ ^[A-Za-z0-9._~+/=-]+$ ]] ||
  die "token holds characters a curl config line cannot carry; refusing to send it"

polled_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)

body=$(mktemp)
trap 'rm -f "$body"' EXIT

# `error` empty means a usable reading. `raw` is whatever came back.
#
# Only the two windows are lifted out of `raw`, because only they are read
# again — everything else the endpoint reports, including a per-model weekly
# limit that these two do not cover, stays in `raw` rather than being copied
# into a second place that can disagree with the first.
emit() {
  local error="$1" raw="$2"
  jq -n -c \
    --arg polled_at "$polled_at" \
    --arg token_source "$token_source" \
    --arg error "$error" \
    --argjson raw "$raw" \
    '{
       polled_at: $polled_at,
       token_source: $token_source,
       error: (if $error == "" then null else $error end),
       five_hour: $raw.five_hour,
       seven_day: $raw.seven_day,
       raw: $raw
     }'
  # Also said out loud, because a caller filtering the snapshot for the figure
  # it wanted sees a column of nulls and no reason for them. A measuring
  # instrument that has stopped measuring has to be able to say so.
  [[ -z $error ]] || { echo "spike-window: $error" >&2; exit 1; }
}

# The token goes in on stdin as a curl config file. Passing it as -H would put
# it in argv, where any process on the box can read it off /proc — the same
# leak A6 rules out for the guest, and the reason the worker takes its token
# over stdin rather than through `limactl shell -- env`.
curl_status=0
http_code=$(
  printf 'header = "Authorization: Bearer %s"\nheader = "anthropic-beta: %s"\n' "$token" "$beta" |
    curl --silent --show-error --config - \
      --max-time 15 \
      --output "$body" \
      --write-out '%{http_code}' \
      "$url"
) || curl_status=$?

if jq -e 'type == "object"' "$body" >/dev/null 2>&1; then
  raw=$(jq -c . "$body")
else
  raw=$(jq -Rs '{unparsed: .}' <"$body")
fi

[[ $curl_status -eq 0 ]] || emit "curl exited $curl_status" "$raw"
[[ $http_code =~ ^2[0-9][0-9]$ ]] || emit "HTTP $http_code" "$raw"

# Checked rather than assumed: this is a measuring instrument, and a reading
# taken from a moved schema silently poisons every calibration that follows.
jq -e '.five_hour.utilization | type == "number"' <<<"$raw" >/dev/null 2>&1 ||
  emit "response carries no numeric five_hour.utilization" "$raw"

emit "" "$raw"
