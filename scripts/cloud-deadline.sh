#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: cloud-deadline --own-id ID --worker-name NAME --deadline-epoch EPOCH

Waits until an absolute deadline, deletes the named worker, verifies its
absence, and then deletes the orchestrator. DIGITALOCEAN_ACCESS_TOKEN is
required in the environment.
EOF
}

die() {
  echo "cloud-deadline: $1" >&2
  exit 2
}

own_id=""
worker_name=""
deadline_epoch=""
api="${CLOUD_DEADLINE_API:-https://api.digitalocean.com/v2}"
worker_tag="${CLOUD_DEADLINE_WORKER_TAG:-barbarosa-worker}"
retry_seconds="${CLOUD_DEADLINE_RETRY_SECONDS:-10}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --own-id) own_id="${2:-}"; shift 2 ;;
    --worker-name) worker_name="${2:-}"; shift 2 ;;
    --deadline-epoch) deadline_epoch="${2:-}"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

[[ $own_id =~ ^[0-9]+$ ]] || die "--own-id must be a droplet id"
[[ -n $worker_name ]] || die "--worker-name is required"
[[ $deadline_epoch =~ ^[1-9][0-9]*$ ]] || die "--deadline-epoch must be a Unix time"
[[ -n ${DIGITALOCEAN_ACCESS_TOKEN:-} ]] || die "DIGITALOCEAN_ACCESS_TOKEN is unset"

api_request() {
  local method="$1" path="$2"
  printf 'header = "Authorization: Bearer %s"\n' "$DIGITALOCEAN_ACCESS_TOKEN" |
    curl --silent --show-error --fail-with-body --config - \
      --max-time 30 --retry 3 --retry-all-errors --retry-delay 2 \
      --request "$method" "$api/$path"
}

worker_ids() {
  api_request GET "droplets?tag_name=$worker_tag&per_page=200" |
    jq -r --arg name "$worker_name" '.droplets[] | select(.name == $name) | .id'
}

remaining="$((deadline_epoch - $(date +%s)))"
[[ $remaining -le 0 ]] || sleep "$remaining"
echo "cloud-deadline: the cloud deadline has arrived" >&2

while true; do
  ids="$(worker_ids)" || {
    echo "cloud-deadline: cannot list workers; keeping the orchestrator alive" >&2
    sleep "$retry_seconds"
    continue
  }
  [[ -n $ids ]] || break
  while read -r worker_id; do
    [[ -n $worker_id ]] || continue
    api_request DELETE "droplets/$worker_id" >/dev/null || true
  done <<<"$ids"
  sleep "$retry_seconds"
done

until api_request DELETE "droplets/$own_id" >/dev/null; do
  echo "cloud-deadline: cannot delete orchestrator $own_id; retrying" >&2
  sleep "$retry_seconds"
done
