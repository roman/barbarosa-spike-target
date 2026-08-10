#!/usr/bin/env bash
# shellcheck shell=bash
#
# Runs one spike task inside a Lima NixOS VM instead of on the laptop. The
# session gets bypassPermissions either way; the VM bounds where that grant
# reaches.
#
# Nothing is mounted from the host, so the project travels as a git push over
# Lima's own SSH forward into a bare repo inside the guest, and the work
# travels back as a branch fetched from the guest's working clone. Git never
# touches GitHub, so no ssh-agent, deploy key, or PAT is involved.
#
# Expected env (set by the Nix wrapper):
#   SANDBOX_LIMA_YAML        path to lima.yaml in /nix/store
#
# Expected env (set by the user):
#   CLAUDE_CODE_OAUTH_TOKEN  from `claude setup-token` on the host

# One VM per label, so runs with different labels are independent and can be
# launched together. That is the only way to ask whether the shared rate window
# caps parallelism ahead of the worker count, which is A1.
INSTANCE_PREFIX="${SANDBOX_INSTANCE_PREFIX:-barbarosa-worker}"
GUEST_OUT_DIR="/tmp/spike-out"
# Outside GUEST_OUT_DIR, which the launcher clears before every run.
GUEST_RUNNER="/tmp/spike-runner.sh"
# A ceiling on waiting, not on the job: the job is detached and keeps running.
# The longest run recorded so far is 668 seconds, so this is an order of
# magnitude of headroom before the wrapper stops watching and says where to
# look.
SANDBOX_RUN_TIMEOUT="${SANDBOX_RUN_TIMEOUT:-7200}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/barbarosa"

sandbox_usage() {
  cat <<'EOF'
Usage: spike-sandbox --label L --task-file F --model M --permission-mode P
                     [--out-dir DIR] [--reset]

Runs one spike task inside the barbarosa worker VM and brings back both the
ledger row and the branch the session committed.

Required:
  --label            Ledger label for this run (e.g. s1-01). Also names the
                     branch the work comes back on.
  --task-file        Prompt file, given as a path inside this repository. It
                     must be committed: the guest sees the pushed tree, not the
                     working tree.
  --model            Model to run (e.g. sonnet, opus).
  --permission-mode  Passed through to claude in the guest. bypassPermissions
                     is the point of running in a VM.
  --max-budget-usd   Ceiling on what the run may spend, passed through. Bounds
                     what one runaway session takes from an allowance every
                     other worker shares.

Optional:
  --out-dir          Host spike directory (default: $PWD/spikes/s1).
  --reset            Delete the worker VM first, so the run starts on a guest
                     no earlier session has touched.
  --warm             Build the image, boot the worker and seed the repository,
                     then stop without running the task. Used to take VM setup
                     out of the way before timing concurrent runs.
  --attach           Rejoin a run already in flight on the worker instead of
                     starting one: wait for it to finish, then collect the
                     capture and the branch. The job is detached from the
                     connection that started it, so losing that connection
                     costs the wrapper rather than the run.

Requires CLAUDE_CODE_OAUTH_TOKEN in the environment. It is piped to the guest
over stdin per run, so it stays out of argv and off the worker's disk.

BARBAROSA_PUSH_TOKEN is optional and travels the same way. Mint one with
spike-push-token; it expires in an hour, so mint it per run rather than keeping
one. Without it the guest can still commit, and any push to a remote that wants
authentication fails.
EOF
}

# Every failure that reaches here is part of the night's account, so the reason
# is kept for the exit handler to write down. The ending is not set here: by the
# time the capture is being collected the run has already ended for a reason of
# its own, and overwriting it with "the wrapper died" would lose the answer.
sandbox_die() {
  echo "spike-sandbox: $1" >&2
  ACCOUNT_DETAIL="$1"
  exit 2
}

# The account is armed before anything can fail and written from a trap, because
# the case it exists to catch is the night that produced no run at all. A row
# written only on the paths that reached a guest would be missing from exactly
# the mornings that need it.
sandbox_arm_account() {
  ACCOUNT_OUT="$1/account.jsonl"
  ACCOUNT_LABEL="$2"
  ACCOUNT_ENDING="RunNeverStarted"
  ACCOUNT_STARTED_AT=""
  ACCOUNT_EXIT_CODE=""
  ACCOUNT_COMMITS=""
  ACCOUNT_DETAIL=""
  mkdir -p "$1"
  trap sandbox_on_exit EXIT
}

sandbox_on_exit() {
  rm -f "${RUNTIME_LIMA_YAML:-}"
  [[ -n ${ACCOUNT_ENDING:-} ]] || return 0

  local args=(--out "$ACCOUNT_OUT" --label "$ACCOUNT_LABEL" --ending "$ACCOUNT_ENDING")
  [[ -n $ACCOUNT_STARTED_AT ]] && args+=(--started-at "$ACCOUNT_STARTED_AT")
  [[ -n $ACCOUNT_EXIT_CODE ]] && args+=(--exit-code "$ACCOUNT_EXIT_CODE")
  [[ -n $ACCOUNT_COMMITS ]] && args+=(--commits "$ACCOUNT_COMMITS")
  [[ -n $ACCOUNT_DETAIL ]] && args+=(--detail "$ACCOUNT_DETAIL")
  [[ -n ${WORK_BRANCH:-} ]] && args+=(--branch "$WORK_BRANCH")
  [[ -n ${INSTANCE:-} ]] && args+=(--worker "$INSTANCE")

  # A failure to record the night must not also decide its exit status: the
  # run's own outcome is the one the caller is owed.
  "$SPIKE_ACCOUNT" "${args[@]}" ||
    echo "spike-sandbox: could not write the account row to $ACCOUNT_OUT" >&2
}

# Every guest command goes through ssh with an explicit -T. limactl shell
# allocates a pty when its stdout is a terminal, and a pty echoes stdin back to
# the host terminal -- which would print the token into scrollback, tmux logs,
# and anything recording the session. A pty would also translate LF in the tar
# stream below. -T removes the guesswork from both.
sandbox_ssh() {
  ssh -T -F "$HOME/.lima/$INSTANCE/ssh.config" "lima-$INSTANCE" "$@"
}

sandbox_main() {
  : "${SANDBOX_LIMA_YAML:?internal: SANDBOX_LIMA_YAML not set by wrapper}"

  local label="" task_file="" model="" permission_mode="" reset="" warm="" attach=""
  local max_budget_usd=""
  local out_dir="$PWD/spikes/s1"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --label) label="${2:-}"; shift 2 ;;
      --task-file) task_file="${2:-}"; shift 2 ;;
      --model) model="${2:-}"; shift 2 ;;
      --permission-mode) permission_mode="${2:-}"; shift 2 ;;
      --max-budget-usd) max_budget_usd="${2:-}"; shift 2 ;;
      --out-dir) out_dir="${2:-}"; shift 2 ;;
      --reset) reset="yes"; shift ;;
      --warm) warm="yes"; shift ;;
      --attach) attach="yes"; shift ;;
      -h | --help) sandbox_usage; exit 0 ;;
      *) sandbox_usage >&2; sandbox_die "unknown argument: $1" ;;
    esac
  done

  [[ -n $label ]] || { sandbox_usage >&2; sandbox_die "--label is required"; }
  [[ -n $task_file ]] || { sandbox_usage >&2; sandbox_die "--task-file is required"; }
  [[ -n $model ]] || { sandbox_usage >&2; sandbox_die "--model is required"; }
  [[ -n $permission_mode ]] || { sandbox_usage >&2; sandbox_die "--permission-mode is required"; }
  [[ -n $max_budget_usd ]] || { sandbox_usage >&2; sandbox_die "--max-budget-usd is required"; }

  # Armed here, before the token and the repository are checked, because an
  # expired token is the likeliest way for an unattended night to produce no
  # run at all — and a check that refuses before the account exists leaves that
  # night indistinguishable from one nobody scheduled.
  out_dir="$(realpath -m "$out_dir")"
  sandbox_arm_account "$out_dir" "$label"

  # Warming builds an image and boots a worker without running anything, so
  # there is no night to account for. It is cleared here rather than at the end
  # of the warm path, so a warm that fails partway does not invent a night
  # nobody intended to run. Arming still happened, because the exit handler also
  # owns the temporary Lima config.
  if [[ -n $warm ]]; then
    ACCOUNT_ENDING=""
  fi

  [[ -n ${CLAUDE_CODE_OAUTH_TOKEN:-} ]] || sandbox_die "CLAUDE_CODE_OAUTH_TOKEN is unset; run \`claude setup-token\` on the host"
  sandbox_check_token

  [[ -z ${BARBAROSA_PUSH_TOKEN:-} ]] ||
    sandbox_check_secret_line BARBAROSA_PUSH_TOKEN "$BARBAROSA_PUSH_TOKEN"

  PROJECT_ROOT="$(git rev-parse --show-toplevel)"
  PROJECT_NAME="$(basename "$PROJECT_ROOT")"
  WORK_BRANCH="spike/$label"

  # Lima names allow neither underscores nor uppercase, and the label regex
  # permits both.
  INSTANCE="$INSTANCE_PREFIX-$(printf '%s' "$label" | tr '[:upper:]_.' '[:lower:]--')"
  echo ">>> Worker: $INSTANCE"

  sandbox_preflight "$label" "$task_file"

  sandbox_build_image
  [[ -n $reset ]] && sandbox_reset_vm
  sandbox_start_vm

  # Lima appends a .linux/.darwin suffix to the guest home, so ask rather than
  # assume. Single quotes are intentional: $HOME must expand in the guest.
  # shellcheck disable=SC2016
  GUEST_HOME="$(sandbox_ssh 'echo $HOME')"
  GUEST_PROJECT_DIR="$GUEST_HOME/$PROJECT_NAME"

  # Rejoining a run whose launching wrapper is gone. Without this the detached
  # job survives a lost connection but its capture cannot be collected, which
  # makes the property true and useless. Seeding is skipped deliberately: the
  # guest is mid-run against the tree it was given, and re-seeding would move
  # the repository under a live session.
  if [[ -n $attach ]]; then
    local attach_rc=0
    # Committing to watch a job this wrapper did not start, so the same default
    # applies as after a launch: if it dies or gives up here, it stopped
    # watching rather than found that nothing ran. ACCOUNT_STARTED_AT stays
    # unset either way — the wrapper that launched the job is the one that knows
    # when, and guessing here would date the night wrongly.
    ACCOUNT_ENDING="WrapperStoppedWatching"
    sandbox_wait_for_spike "$label" || attach_rc=$?
    sandbox_record_ending "$attach_rc"
    sandbox_pull_capture "$out_dir" || sandbox_die "capture was lost; recover it from $GUEST_OUT_DIR with: limactl shell $INSTANCE"
    sandbox_pull_branch
    return "$attach_rc"
  fi

  sandbox_seed_project

  # Building the image, booting, and evaluating nixpkgs in the guest all happen
  # before the measured interval, but they stagger when the interval starts. A
  # batch that wants its runs live at the same moment warms each worker first.
  if [[ -n $warm ]]; then
    echo ">>> Warm: $INSTANCE ready"
    return 0
  fi

  local run_rc=0
  sandbox_run_spike "$label" "$TASK_FILE_REL" "$model" "$permission_mode" "$max_budget_usd" || run_rc=$?
  sandbox_record_ending "$run_rc"

  sandbox_pull_capture "$out_dir" || sandbox_die "capture was lost; recover it from $GUEST_OUT_DIR with: limactl shell $INSTANCE"
  sandbox_pull_branch

  return "$run_rc"
}

# The host sees a code, not a reason. A run stopped at its cost ceiling and a
# run that died of an API error both arrive here as a non-zero number, so both
# are recorded as RunCrashed and the code is kept verbatim. Splitting them needs
# a ceiling to have actually fired once, so its code can be read rather than
# assumed.
sandbox_record_ending() {
  local rc="$1"
  ACCOUNT_EXIT_CODE="$rc"
  if [[ $rc -eq 0 ]]; then
    ACCOUNT_ENDING="RunFinished"
  else
    ACCOUNT_ENDING="RunCrashed"
  fi
}

# `claude setup-token` runs an interactive browser flow and prints prose around
# the token, so `$(claude setup-token)` captures the prose too. Only the first
# line of the value crosses to the guest, which turns into a 401 three minutes
# and one VM boot later. These checks reject the mangled shapes here instead.
# Both secrets cross as one line each and are read back in order, so anything
# that changes a value's line count or its edges desynchronises the pair or
# arrives subtly wrong. A carriage return is the one that hides best: it
# survives `read`, is invisible in a terminal, and surfaces as a 401 minutes
# later with nothing to point at.
sandbox_check_secret_line() {
  local name="$1" value="$2"

  [[ $value != *$'\n'* ]] ||
    sandbox_die "$name spans multiple lines; it holds command output rather than a secret"
  [[ $value != *$'\r'* ]] ||
    sandbox_die "$name contains a carriage return; it was captured on a machine using CRLF line endings"
  [[ $value == "${value#[[:space:]]}" && $value == "${value%[[:space:]]}" ]] ||
    sandbox_die "$name has leading or trailing whitespace"
}

sandbox_check_token() {
  local token="$CLAUDE_CODE_OAUTH_TOKEN"

  sandbox_check_secret_line CLAUDE_CODE_OAUTH_TOKEN "$token"
  # An API key here fails as a 401, and the tempting repair -- moving it to
  # ANTHROPIC_API_KEY -- runs the spike on metered credits that never touch the
  # subscription's window. That run bills real money and answers the allowance
  # question with "it never ran out", so it is worth naming exactly.
  [[ $token != sk-ant-api* ]] ||
    sandbox_die "CLAUDE_CODE_OAUTH_TOKEN holds an API key (sk-ant-api…), which the OAuth endpoint rejects.
               Do not move it to ANTHROPIC_API_KEY: that bills metered credits and never trips the
               subscription's rate window, which is the thing S1 exists to measure.
               Mint a subscription token with \`claude setup-token\` (it prints sk-ant-oat…)."

  # Deliberately loose: reject what a mis-capture looks like without pinning a
  # token format that Anthropic can change.
  [[ $token == sk-ant-* && ${#token} -ge 40 ]] ||
    sandbox_die "CLAUDE_CODE_OAUTH_TOKEN does not look like a token (expected sk-ant-… of 40+ chars, got ${#token} chars)"
}

sandbox_preflight() {
  local label="$1" task_file="$2"

  # Rejected here rather than in the guest, where an invalid ref would surface
  # only after an image build and a VM boot.
  [[ $label =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
    sandbox_die "--label must match [A-Za-z0-9][A-Za-z0-9._-]* (it becomes a branch name)"

  [[ -f $task_file ]] || sandbox_die "task file not found: $task_file"

  if [[ -n "$(git -C "$PROJECT_ROOT" status --porcelain --untracked-files=no)" ]]; then
    echo "               the guest only sees committed work; commit or stash first" >&2
    git -C "$PROJECT_ROOT" status --short --untracked-files=no >&2
    sandbox_die "host worktree has uncommitted changes"
  fi

  TASK_FILE_REL="$(realpath --relative-to="$PROJECT_ROOT" "$task_file")"
  git -C "$PROJECT_ROOT" cat-file -e "HEAD:$TASK_FILE_REL" 2>/dev/null ||
    sandbox_die "task file is not committed: $TASK_FILE_REL"

  # A run costs allowance that cannot be recovered, so an existing branch is
  # never silently overwritten.
  if git -C "$PROJECT_ROOT" show-ref --verify --quiet "refs/heads/$WORK_BRANCH"; then
    sandbox_die "branch '$WORK_BRANCH' already exists; pick another --label or delete it"
  fi

  GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-$(git -C "$PROJECT_ROOT" config user.name || true)}"
  GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-$(git -C "$PROJECT_ROOT" config user.email || true)}"
  if [[ -z $GIT_AUTHOR_NAME || -z $GIT_AUTHOR_EMAIL ]]; then
    sandbox_die "set git user.name and user.email, or export GIT_AUTHOR_NAME and GIT_AUTHOR_EMAIL"
  fi
}

sandbox_build_image() {
  echo ">>> Building worker VM image (slow on first run)"
  local out img=""
  out="$(nix build --no-link --print-out-paths "$PROJECT_ROOT#worker-vm-image")"
  for candidate in "$out/nixos.qcow2" "$out"/*.qcow2 "$out"/*.img; do
    if [[ -f $candidate ]]; then
      img="$candidate"
      break
    fi
  done
  [[ -n $img ]] || sandbox_die "no qcow2 found in $out"
  export SANDBOX_VM_IMAGE="$img"

  # Lima stores the instance config at creation time, so a running instance
  # keeps its original disk no matter what was rebuilt. Without this check an
  # edit to worker.nix would be measured against the previous image.
  mkdir -p "$STATE_DIR"
  local stamp="$STATE_DIR/$INSTANCE.image"
  if [[ -f $stamp && "$(cat "$stamp")" != "$img" ]]; then
    echo ">>> Worker image changed; recreating VM"
    sandbox_reset_vm
  fi
  printf '%s\n' "$img" >"$stamp"

  # Lima does not expand env references in images.location, so substitute here.
  # Removed by the exit handler, which already owns EXIT for the account row.
  RUNTIME_LIMA_YAML="$(mktemp /tmp/barbarosa-lima-XXXXXX.yaml)"
  sed "s|__SANDBOX_VM_IMAGE__|$SANDBOX_VM_IMAGE|g" "$SANDBOX_LIMA_YAML" >"$RUNTIME_LIMA_YAML"
}

sandbox_reset_vm() {
  if limactl list -q 2>/dev/null | grep -qx "$INSTANCE"; then
    echo ">>> Deleting VM '$INSTANCE'"
    limactl delete --force "$INSTANCE"
  fi
}

sandbox_start_vm() {
  if limactl list -q 2>/dev/null | grep -qx "$INSTANCE"; then
    if [[ "$(limactl list -f '{{.Status}}' "$INSTANCE" 2>/dev/null)" != "Running" ]]; then
      echo ">>> Starting VM '$INSTANCE'"
      limactl start "$INSTANCE"
    fi
  else
    echo ">>> Creating VM '$INSTANCE'"
    limactl start --tty=false --name="$INSTANCE" "$RUNTIME_LIMA_YAML"
  fi
}

sandbox_git_ssh() {
  GIT_SSH_COMMAND="ssh -F \"$HOME/.lima/$INSTANCE/ssh.config\"" git -C "$PROJECT_ROOT" "$@"
}

sandbox_seed_project() {
  echo ">>> Seeding repository into VM"
  # HEAD is pointed at base so the clone below checks something out; a bare
  # repo otherwise defaults to a branch name nothing was pushed to.
  sandbox_ssh "
    git init -q --bare '$GUEST_PROJECT_DIR.git'
    git -C '$GUEST_PROJECT_DIR.git' symbolic-ref HEAD refs/heads/base
  "

  sandbox_git_ssh push -q --force \
    "lima-$INSTANCE:$GUEST_PROJECT_DIR.git" "HEAD:refs/heads/base"

  sandbox_ssh "test -d '$GUEST_PROJECT_DIR/.git'" ||
    sandbox_ssh "git clone -q '$GUEST_PROJECT_DIR.git' '$GUEST_PROJECT_DIR'"

  # The branch is cut here rather than asked of the session, so task text stays
  # free of naming conventions and the fetch below knows what to look for even
  # when the run failed.
  # The credential helper is configured here and holds no secret: it reads the
  # token from the environment of whatever runs git. Writing the token into a
  # remote URL would land it in .git/config, and passing it as `git -c
  # http.extraHeader` would land it in argv. Both break A8 by the back door,
  # which is why the helper exists rather than either shortcut. \$ is escaped so
  # the name survives to the guest instead of expanding here.
  #
  # Bound to github.com rather than configured for every host. An unscoped
  # helper answers any host that asks, so a session pushing to a mistyped
  # remote or following a redirect would hand the installation token to
  # whoever was on the other end. It is the only containment the helper can
  # offer, since the session holds the token in its own environment regardless.
  sandbox_ssh "
    set -euo pipefail
    cd '$GUEST_PROJECT_DIR'
    git fetch -q origin
    git checkout -q -B '$WORK_BRANCH' origin/base
    git config user.name '$GIT_AUTHOR_NAME'
    git config user.email '$GIT_AUTHOR_EMAIL'
    git config credential.https://github.com.helper '!f() { echo username=x-access-token; echo \"password=\$BARBAROSA_PUSH_TOKEN\"; }; f'
  "
}

# The job runs detached from the connection that starts it, and the wrapper
# then waits for it over connections it can lose and remake. A job that dies
# with its SSH session cannot be left running overnight, cannot survive a
# laptop lid, and makes every future resume feature a rewrite rather than an
# addition. Waiting is still the default, so the wrapper's contract is
# unchanged: it returns when the job is done, carrying the job's status.
#
# The exit code crosses back through a file rather than through ssh, because
# the connection that would have carried it is the thing being made
# disposable.
sandbox_run_spike() {
  local label="$1" task_file_rel="$2" model="$3" permission_mode="$4" max_budget_usd="$5"

  # A failed launch has to stop here rather than return. The caller runs this
  # under `|| run_rc=$?`, which suppresses errexit for everything it calls, so
  # falling through would reach the wait — and the wait would find the marker
  # file from the previous run under this label, because clearing that directory
  # is the first thing the launch does and the launch is what just failed. A run
  # that never started would then be recorded as finished, with yesterday's exit
  # code. Dying instead leaves the ending at RunNeverStarted, which is what
  # happened.
  sandbox_launch_spike "$label" "$task_file_rel" "$model" "$permission_mode" "$max_budget_usd" ||
    sandbox_die "could not launch $label on $INSTANCE"
  sandbox_wait_for_spike "$label"
}

# Written as a file rather than passed as a command string: the runner has to
# survive the launching shell, and quoting a multi-line script through ssh,
# setsid and bash -c in one expression is a defect waiting to happen. It sits
# outside GUEST_OUT_DIR because the launcher clears that directory.
sandbox_launch_spike() {
  local label="$1" task_file_rel="$2" model="$3" permission_mode="$4" max_budget_usd="$5"
  echo ">>> Launching $label in VM (model: $model, mode: $permission_mode)"

  # Checked explicitly, like the launch below it. The caller suppresses errexit
  # for this whole function, so a guest that could not be written to would
  # otherwise go unnoticed and then be launched against a missing or stale
  # runner — which exits 0, because the child is detached, leaving the wrapper
  # polling for a marker nothing will ever write.
  sandbox_ssh "cat > '$GUEST_RUNNER'" <<EOF || return $?
#!/usr/bin/env bash
# Not errexit: the exit code of the run is the payload, so a failing run has to
# reach the marker write rather than abort before it.
set -uo pipefail
cd '$GUEST_PROJECT_DIR'
rc=0
nix run .#spike-run -- \
  --label '$label' \
  --task-file '$task_file_rel' \
  --repo '$GUEST_PROJECT_DIR' \
  --model '$model' \
  --permission-mode '$permission_mode' \
  --max-budget-usd '$max_budget_usd' \
  --out-dir '$GUEST_OUT_DIR' >>'$GUEST_OUT_DIR/run.log' 2>&1 || rc=\$?
# Written last and atomically. A reader that finds this file must be able to
# conclude the run is over, so a half-written code cannot be observable.
printf '%s\n' "\$rc" >'$GUEST_OUT_DIR/.exit_code.tmp'
mv '$GUEST_OUT_DIR/.exit_code.tmp' '$GUEST_OUT_DIR/.exit_code'
EOF

  # The token crosses on stdin and is read into a shell variable in the guest.
  # It never appears in argv, so it stays out of `ps` on the worker, and
  # nothing writes it to disk. That property is what A6 asserts, and
  # spike-audit checks it against a live worker. The detached child inherits
  # the exported variable, so the property survives the change.
  # Two secrets now, one per line, read in the order they are written. The push
  # credential travels exactly as the subscription token does, because A8 is the
  # claim that it inherits that property by being delivered the same way rather
  # than by resembling it. An unset push token still sends its line, so the
  # second read cannot consume something that was never meant for it.
  printf '%s\n%s\n' "$CLAUDE_CODE_OAUTH_TOKEN" "${BARBAROSA_PUSH_TOKEN:-}" |
    sandbox_ssh "
      set -euo pipefail
      IFS= read -r CLAUDE_CODE_OAUTH_TOKEN
      IFS= read -r BARBAROSA_PUSH_TOKEN || BARBAROSA_PUSH_TOKEN=''
      export CLAUDE_CODE_OAUTH_TOKEN BARBAROSA_PUSH_TOKEN
      rm -rf '$GUEST_OUT_DIR'
      mkdir -p '$GUEST_OUT_DIR'
      # setsid detaches into a new session, so the runner has no controlling
      # terminal to be hung up on when sshd reaps this one. Redirecting all
      # three streams is what lets the ssh command return instead of waiting on
      # a pipe the child still holds open.
      setsid bash '$GUEST_RUNNER' </dev/null >/dev/null 2>&1 &
      # Long enough for setsid to fork; the wait loop tolerates it not having
      # started, so this only keeps the common case quiet.
      sleep 1
    " || return $?

  # Recorded only once the guest has the job, so a launch that failed leaves
  # both of these unset and the night is accounted for as one that never
  # started. The host's clock rather than the guest's: spike-run stamps its own
  # start minutes later on a cold worker, and not at all when the guest never
  # gets that far, while "did a job start after the lid closed" is a question
  # about this instant.
  ACCOUNT_STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  # From here the run outlives this wrapper, so the truthful default becomes
  # that the wrapper stopped watching rather than that nothing ran. Without it a
  # SIGTERM before the marker appears would record RunNeverStarted over a start
  # time, which is a row that contradicts itself. sandbox_record_ending replaces
  # it the moment a real outcome is known.
  ACCOUNT_ENDING="WrapperStoppedWatching"
}

# Polls for the marker over a fresh connection each time. Every failure here is
# treated as "not finished yet" rather than as an error, because a refused or
# dropped connection is the case this design exists to survive.
sandbox_wait_for_spike() {
  local label="$1"
  local interval="${SANDBOX_POLL_INTERVAL:-10}"
  local waited=0 code=""

  echo ">>> Waiting for $label (detached; polling every ${interval}s)"

  while true; do
    code="$(sandbox_ssh "cat '$GUEST_OUT_DIR/.exit_code' 2>/dev/null" 2>/dev/null || true)"
    if [[ $code =~ ^[0-9]+$ ]]; then
      echo ">>> $label finished after ${waited}s with exit code $code"
      return "$code"
    fi

    if [[ $waited -ge $SANDBOX_RUN_TIMEOUT ]]; then
      # Both callers set this before waiting, and setting it again costs
      # nothing next to a row whose ending contradicts its own detail. The job
      # is detached, so expiring here bounds the watching rather than the run.
      ACCOUNT_ENDING="WrapperStoppedWatching"
      sandbox_die "job did not finish within ${SANDBOX_RUN_TIMEOUT}s; it may still be running. Inspect with: limactl shell $INSTANCE, and recover from $GUEST_OUT_DIR"
    fi

    sleep "$interval"
    waited=$((waited + interval))
  done
}

sandbox_pull_capture() {
  local out_dir="$1"
  echo ">>> Retrieving capture from VM"

  local staging
  staging="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '$staging'" RETURN

  sandbox_ssh "tar -C '$GUEST_OUT_DIR' -cf - ." | tar -C "$staging" -xf - || return 1
  [[ -f "$staging/ledger.jsonl" ]] || return 1

  mkdir -p "$out_dir/runs"
  # Concurrent wrappers append here, and rows run to several kilobytes, so a
  # bare >> interleaves them into corruption.
  flock "$out_dir/.ledger.lock" cat "$staging/ledger.jsonl" >>"$out_dir/ledger.jsonl"
  if [[ -d "$staging/runs" ]]; then
    find "$staging/runs" -mindepth 1 -maxdepth 1 -exec mv -t "$out_dir/runs" {} +
  fi
  echo ">>> Ledger row appended to $out_dir/ledger.jsonl"
}

sandbox_pull_branch() {
  # Each run fetches a different branch, but every fetch writes the one shared
  # FETCH_HEAD in this repository. The transfer is local and quick, so
  # serializing costs nothing worth measuring. The lock is held on a descriptor
  # rather than passed to flock as a command, since the fetch runs through a
  # shell function.
  local rc=0
  (
    flock 9
    sandbox_git_ssh fetch -q "lima-$INSTANCE:$GUEST_PROJECT_DIR" "+$WORK_BRANCH:$WORK_BRANCH"
  ) 9>"$STATE_DIR/$PROJECT_NAME-fetch.lock" || rc=$?

  if [[ $rc -ne 0 ]]; then
    echo "warning: could not fetch '$WORK_BRANCH' from the VM" >&2
    # ACCOUNT_COMMITS stays unset, so the account says the branch never came
    # back rather than that it came back empty. Those are different mornings.
    return
  fi

  # The branch exists whether or not the session committed, so count rather
  # than trust the fetch succeeding.
  local commits
  commits="$(git -C "$PROJECT_ROOT" rev-list --count "HEAD..$WORK_BRANCH" 2>/dev/null || echo 0)"
  ACCOUNT_COMMITS="$commits"
  if [[ $commits == 0 ]]; then
    echo ">>> Session committed nothing; branch '$WORK_BRANCH' matches HEAD" >&2
  else
    echo ">>> $commits commit(s) on '$WORK_BRANCH' (review: git log HEAD..$WORK_BRANCH)"
  fi
}
