#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
mkdir -p "$work_dir/bin"

cat >"$work_dir/bin/curl" <<'EOF'
#!/usr/bin/env bash
method="GET"
url=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --request) method="$2"; shift 2 ;;
    http*) url="$1"; shift ;;
    *) shift ;;
  esac
done
cat >/dev/null
printf '%s %s\n' "$method" "$url" >>"$CLOUD_TEST_CALLS"
if [[ $method == GET ]]; then
  if [[ ! -f $CLOUD_TEST_WORKER_DELETED ]]; then
    printf '%s' '{"droplets":[{"id":700,"name":"barbarosa-worker-s1-03"},{"id":701,"name":"barbarosa-worker-other"}]}'
  else
    printf '%s' '{"droplets":[{"id":701,"name":"barbarosa-worker-other"}]}'
  fi
elif [[ $url == */droplets/700 ]]; then
  : >"$CLOUD_TEST_WORKER_DELETED"
fi
EOF
chmod +x "$work_dir/bin/curl"

calls="$work_dir/calls"
worker_deleted="$work_dir/worker-deleted"
PATH="$work_dir/bin:$PATH" CLOUD_TEST_CALLS="$calls" \
  CLOUD_TEST_WORKER_DELETED="$worker_deleted" \
  CLOUD_DEADLINE_API=https://example.invalid/v2 CLOUD_DEADLINE_RETRY_SECONDS=0 \
  DIGITALOCEAN_ACCESS_TOKEN=dop_v1_test \
  bash "$SCRIPT_DIR/cloud-deadline.sh" --own-id 900 \
    --worker-name barbarosa-worker-s1-03 --deadline-epoch 1

grep -q 'DELETE https://example.invalid/v2/droplets/700' "$calls"
grep -q 'DELETE https://example.invalid/v2/droplets/900' "$calls"
if grep -q 'droplets/701' "$calls"; then
  echo "FAIL: deleted another run's worker" >&2
  exit 1
fi
echo "3 passed, 0 failed"
