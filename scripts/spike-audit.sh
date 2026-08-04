#!/usr/bin/env bash
#
# spike-audit — check a running worker for the injected credential.
#
# A6 says the token crosses to the guest on stdin and stays off argv and off
# disk. Nothing had ever looked while a session was actually holding one, so
# the assumption was resting on how the pipe was written rather than on what
# the guest looks like from the inside.
#
# The token reaches this script on stdin and never leaves the shell's own
# memory: every comparison is a bash pattern match, and the one external
# search takes its pattern through a process substitution, which is a pipe
# rather than a file or an argument. An audit that wrote the secret into the
# guest's argv or filesystem would manufacture the finding it exists to rule
# out.

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: spike-audit [ROOT...] < token-on-stdin

Run on the worker, with the token the run was given on stdin. Reports where
that value can be found: in any process's arguments, in any process's
environment, and anywhere under the searched roots on disk.

ROOT defaults to /home /root /tmp /var/tmp /etc, which is everything a session
on a worker can write to. Naming roots narrows the disk search; a full default
sweep costs about seventy seconds on a developer laptop and under a second on a
fresh worker, so the tests pass their own directory.

Prints one JSON object. `argv_hits` and `disk_hits` are the A6 assertions and
must be zero. `environ_hits` is expected to be non-zero — the environment is
the channel the token is delivered through — and is reported so the count is
observed rather than assumed.
EOF
}

case "${1:-}" in
  -h | --help) usage; exit 0 ;;
esac

IFS= read -r token || true
[[ -n $token ]] || { echo "spike-audit: no token on stdin" >&2; exit 2; }

# Roots rather than / so the search finishes in seconds. The nix store is
# world-readable and immutable, and a token cannot have been written into it by
# a running session; everything a session can write to is below these.
roots=(/home /root /tmp /var/tmp /etc)
[[ $# -eq 0 ]] || roots=("$@")

# A root that is not there would be skipped by grep and reported as nothing
# found, which for an audit is the wrong answer rather than a missing one.
for root in "${roots[@]}"; do
  [[ -e $root ]] || { echo "spike-audit: no such root: $root" >&2; exit 2; }
done

argv_hits=0
argv_examples=()
while IFS= read -r line; do
  [[ $line == *"$token"* ]] || continue
  argv_hits=$((argv_hits + 1))
  # The command name only. Echoing the matching line would print the token.
  argv_examples+=("${line%% *}")
done < <(ps -eo args= 2>/dev/null || true)

environ_hits=0
environ_examples=()
for environ in /proc/[0-9]*/environ; do
  # `-r` is not enough on its own. It asks the file mode, and /proc/PID/environ
  # is additionally gated by the ptrace access check, so a file this process
  # owns can pass -r and still refuse to open. The redirect is grouped so that
  # its failure belongs to a command whose stderr is being discarded --
  # attaching 2>/dev/null to `tr` leaves the shell reporting the failed open.
  #
  # tr rather than a read loop: the file is NUL-separated and may hold no
  # newline at all, which a `read` loop would swallow whole.
  if [[ $({ tr '\0' '\n' <"$environ"; } 2>/dev/null || true) == *"$token"* ]]; then
    environ_hits=$((environ_hits + 1))
    pid=${environ%/environ}
    pid=${pid#/proc/}
    environ_examples+=("$(tr -d '\0' <"/proc/$pid/comm" 2>/dev/null || echo unknown)")
  fi
done

# -f with a process substitution: the pattern arrives on a pipe, so it is
# neither an argument grep's own /proc entry would expose nor a file left
# behind on the guest being audited.
disk_paths=()
while IFS= read -r path; do
  [[ -n $path ]] || continue
  disk_paths+=("$path")
done < <(grep -rlaF -f <(printf '%s\n' "$token") "${roots[@]}" 2>/dev/null || true)

jq -n -c \
  --argjson argv_hits "$argv_hits" \
  --argjson environ_hits "$environ_hits" \
  --argjson disk_hits "${#disk_paths[@]}" \
  --arg roots "${roots[*]}" \
  --args \
  '{
     argv_hits: $argv_hits,
     environ_hits: $environ_hits,
     disk_hits: $disk_hits,
     searched_roots: ($roots | split(" ")),
     argv_processes: $ARGS.positional[0:$argv_hits],
     environ_processes: $ARGS.positional[$argv_hits:($argv_hits + $environ_hits)],
     disk_paths: $ARGS.positional[($argv_hits + $environ_hits):]
   }' "${argv_examples[@]}" "${environ_examples[@]}" "${disk_paths[@]}"
