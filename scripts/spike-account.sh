#!/usr/bin/env bash
#
# spike-account — what happened while nobody was watching.
#
# A night that never started and a night that ran and was stopped safely look
# the same in the morning: no damage, no bill, no work. Without a record the
# experiment reports a pass it never earned, so this file is the instrument
# rather than the summary. Whether a guard stopped a run, whether a run happened
# at all, whether the dispatcher outlived the lid — all three are read here.
#
# Every field comes from the layer that launched the job, never from the session
# it launched. The session is the party under review. That is also why this is
# separate from the ledger: a ledger row is collected from inside the guest and
# is missing exactly when the night went worst, while a row here can be written
# by a host that never reached the guest at all.
#
# The endings are deliberately coarse. The host sees an exit code, not a reason,
# so a run stopped by its cost ceiling and a run that crashed both arrive as
# RunCrashed. The code is recorded verbatim so the split can be made later,
# once a real ceiling has been observed producing one.

set -euo pipefail

# RunFinished and RunCrashed are the board's names for two of the four endings
# of a Run. The other two — a night that never got as far as a run, and a
# wrapper that stopped watching one still in flight — have no sticky on the
# board, because the board models the job rather than the thing running it.
# Writing no row for those cases would erase the distinction this file exists
# to draw, so they are named here and owed a place on the board.
ENDINGS=(RunFinished RunCrashed RunNeverStarted WrapperStoppedWatching)

usage() {
  cat <<'EOF'
Usage: spike-account --out FILE --label L --ending E [facts...]
       spike-account --read FILE

Appends one row saying when a job started, why it stopped, and whether it left
commits. Every field is supplied by the harness that ran the job.

Required to append:
  --out          JSONL file to append to. Its directory must exist.
  --label        The run's label (e.g. s1-01).
  --ending       One of:
                   RunFinished           the guest reported success
                   RunCrashed            the guest reported a failure; the
                                         cost ceiling also arrives this way
                   RunNeverStarted       nothing was launched
                   WrapperStoppedWatching  gave up waiting; the job may live on

Optional facts, each omitted rather than guessed when unknown:
  --started-at   When the job was launched, as an ISO-8601 UTC instant.
  --exit-code    The code the guest reported.
  --commits      How many commits came back. Zero is a result; absent is not.
  --branch       The branch the work was to come back on.
  --worker       The machine it ran on.
  --detail       One line on what went wrong, for the endings that need it.

Reading:
  --read FILE    Print one line per run. Answering "did anything run, and did
                 it leave anything" needs neither jq nor the transcript.
EOF
}

die() {
  echo "spike-account: $1" >&2
  exit 2
}

out=""
read_from=""
label=""
ending=""
started_at=""
exit_code=""
commits=""
branch=""
worker=""
detail=""

while [[ $# -gt 0 ]]; do
  # A missing value would otherwise make `shift 2` fail, and errexit would end
  # the run with no message at all — which for a recorder means the night goes
  # unrecorded because of a typo.
  case "$1" in
    --*) [[ $# -ge 2 || $1 == --help ]] || die "$1 needs a value" ;;
  esac

  case "$1" in
    --out) out="${2:-}"; shift 2 ;;
    --read) read_from="${2:-}"; shift 2 ;;
    --label) label="${2:-}"; shift 2 ;;
    --ending) ending="${2:-}"; shift 2 ;;
    --started-at) started_at="${2:-}"; shift 2 ;;
    --exit-code) exit_code="${2:-}"; shift 2 ;;
    --commits) commits="${2:-}"; shift 2 ;;
    --branch) branch="${2:-}"; shift 2 ;;
    --worker) worker="${2:-}"; shift 2 ;;
    --detail) detail="${2:-}"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

# One line per run, in the order they were written. The ending leads because it
# is the question being asked; what came back follows because it is the one
# that decides whether the morning has anything to read.
if [[ -n $read_from ]]; then
  [[ -f $read_from ]] || die "account not found: $read_from"
  jq -r '
    # A branch nothing came back on is not worth naming, so the count decides
    # whether it is mentioned at all.
    (if   .commits == null then "no branch fetched"
     elif .commits == 0    then "no commits"
     elif .commits == 1    then "1 commit"
     else "\(.commits) commits"
     end) as $count
    | (if .commits == null or .branch == null then $count
       else "\($count) on \(.branch)" end) as $work
    | ([.ended_at, .label, .ending, $work] | join("  ")) as $line
    | if .detail == null then $line else "\($line)  — \(.detail)" end
  ' "$read_from" 2>/dev/null ||
    die "account is not readable as JSON rows: $read_from"
  exit 0
fi

[[ -n $out ]] || { usage >&2; die "--out is required"; }
[[ -n $label ]] || { usage >&2; die "--label is required"; }
[[ -n $ending ]] || { usage >&2; die "--ending is required"; }

# An ending nobody agreed to reads exactly like one that was, so the vocabulary
# is closed and an unknown name costs the row rather than being written. The
# comparison is against each name in turn: a substring test on the joined array
# accepts any contiguous run of it, so "RunFinished RunCrashed" would pass.
known_ending=""
for name in "${ENDINGS[@]}"; do
  if [[ $ending == "$name" ]]; then
    known_ending="yes"
    break
  fi
done
[[ -n $known_ending ]] || die "unknown ending: $ending (expected one of: ${ENDINGS[*]})"

[[ -z $exit_code || $exit_code =~ ^[0-9]+$ ]] || die "--exit-code must be a number, got: $exit_code"
[[ -z $commits || $commits =~ ^[0-9]+$ ]] || die "--commits must be a number, got: $commits"

ended_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# An unsupplied fact becomes null rather than a zero or an empty string. The
# difference carries meaning here: no commits is a result, and an unknown number
# of commits is not.
row="$(jq -n -c \
  --arg label "$label" \
  --arg ending "$ending" \
  --arg ended_at "$ended_at" \
  --arg started_at "$started_at" \
  --arg exit_code "$exit_code" \
  --arg commits "$commits" \
  --arg branch "$branch" \
  --arg worker "$worker" \
  --arg detail "$detail" \
  '
  def text: if . == "" then null else . end;
  def number: if . == "" then null else tonumber end;
  {
    label: $label,
    worker: ($worker | text),
    branch: ($branch | text),
    started_at: ($started_at | text),
    ended_at: $ended_at,
    ending: $ending,
    exit_code: ($exit_code | number),
    commits: ($commits | number),
    detail: ($detail | text)
  }')"

# Concurrent wrappers append here, as they already do to the ledger beside it.
# A row is normally a few hundred bytes, which a single append writes
# atomically without any help — but `--detail` has no length bound, and a caller
# that passes a long one would interleave with a concurrent wrapper and corrupt
# the one file that is not allowed to lie. The lock costs a line.
#
# It is a dotfile next to the account for the same reason the ledger's is: it is
# machinery, and it is gitignored by that shape.
lock="$(dirname "$out")/.$(basename "$out" .jsonl).lock"
flock "$lock" printf '%s\n' "$row" >>"$out"

printf 'spike-account: %s %s %s\n' "$ended_at" "$label" "$ending" >&2
