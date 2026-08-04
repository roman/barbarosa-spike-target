# spike-run reference

**Script:** `scripts/spike-run.sh` · calls `scripts/spike-window.sh`

`spike-run` runs one headless `claude -p` task and appends a single JSON row
to a ledger file. The row captures inputs, environment fingerprints, timing,
rate-window readings, and the raw result from the CLI. Everything in a row is
either a parameter the caller stated explicitly, a measurement the script took,
or a verbatim copy of what the CLI returned. The design stems from the fact
that the field names in `claude -p --output-format json` are not documented as
stable: if an extractor guesses wrong, the `raw` field lets the row be
re-parsed after the fact rather than requiring the task to be re-run out of the
same allowance the spike is trying to measure.

## Command-line flags

### `--label`

A short string used as the row's primary identifier — `s1-01`, `cal-02`, or
whatever the calling harness supplies. It appears unchanged in the ledger row
and in the diagnostic line written to stderr at the end of the run. The script
does not interpret or validate its format, so a typo goes into the row without
warning.

The flag is required rather than defaulted because a label invented by the
script would be indistinguishable from an intentionally supplied one. A row
with a fabricated label cannot be correlated with the task that produced it.

### `--task-file`

The path to a file whose entire contents are passed as the prompt to
`claude --print`. The script requires the file to exist and to be non-empty
before it starts any other work. An empty file would cause `claude --print ""`
to fall through to reading stdin, which hangs an unattended run indefinitely
with nothing to show for the time spent.

The flag is required because the prompt is part of the measurement. The task
digest recorded in the row is the mechanism for confirming that two rows used
the same prompt; passing the wrong file — one that exists but holds a different
prompt — produces a valid-looking row whose `task_digest` will not match any
other row for the intended task.

### `--repo`

The directory in which `claude` is run. It is passed directly as the working
directory for the subprocess, so a wrong value changes what the session sees
in `ls`, `git log`, and any file operations — it changes what the session does,
not merely how the row is labelled.

The script validates that the path is a directory before starting. It also
refuses to write its output inside `--repo`: if `--out-dir` resolves to a path
that begins with the repo path, the script exits before starting the run. An
unsupervised session pointed at the tree holding the ledger can rewrite the
ledger or the script itself while the run is in flight. The usage message
advises using a throwaway clone because the session is granted whatever
permissions `--permission-mode` allows and may leave the directory in any state.

### `--model`

The model string passed to `claude --model`. The script does not validate the
value; an unrecognised model name results in a non-zero exit code from `claude`,
which is recorded in `exit_code`, and the CLI's error goes to
`run_dir/stderr.log`.

The flag is required because burn is uninterpretable without knowing which
model ran. Different models carry different token costs, different rate-window
weights, and different capability profiles. A row that inherited its model from
an ambient config would be silently uncomparable to rows that named one
explicitly.

### `--permission-mode`

The permission posture passed to `claude --permission-mode`. Valid values are
`acceptEdits`, `auto`, `bypassPermissions`, `manual`, `dontAsk`, and `plan`.
A value the CLI does not recognise causes `claude` to exit non-zero; its
diagnostic goes to `run_dir/stderr.log`.

The flag is required for the same reason as `--model`: a session that cannot
run shell commands does less work and under-reports burn. Two rows taken under
different permission modes are measuring different things. Stating the posture
per run makes it visible in the ledger rather than implicit in the harness that
called the script.

### `--max-budget-usd`

A numeric ceiling on what one run may spend, in the notional dollars the CLI
computes. The script validates that the value matches a non-negative number
before starting and exits with code 2 if it does not.

The flag is required because a session that hit its ceiling was cut short, and
its row cannot be read as the cost of finishing the task. The `total_cost_usd`
field in the row comes from the CLI's own accounting; comparing it against
`max_budget_usd` is how a reader determines whether the run completed normally
or was stopped at the budget limit. Two observed runs spent forty percent of a
rate window between them emitting nothing but deliberation, which was only
visible because the per-run ceiling caused `stop_reason` to say so.

### `--out-dir`

Optional. The directory in which the ledger file and per-run directories are
written. Defaults to `$PWD/spikes/s1`. The script resolves it to an absolute
path and creates it if it does not exist. The ledger file is written at
`<out-dir>/ledger.jsonl`; individual run directories live under
`<out-dir>/runs/`.

## The ledger row

The row is a single-line JSON object. The script writes it to
`<out-dir>/runs/<run-id>/row.json`, then appends it to `<out-dir>/ledger.jsonl`
under a file lock. The fields are described below in the order the script
constructs them.

### `label`

The string supplied to `--label`.

### `started_at`

A UTC ISO-8601 timestamp taken immediately before the rate-window poll that
precedes the run. It is also embedded in the run directory name, with colons
replaced by hyphens.

### `session_id`

A UUID generated by `uuidgen` at the start of the script. It is passed to
`claude` via `--session-id` so the session's transcript in
`~/.claude/projects/` can be found and copied into the run directory. The script
locates the transcript by this UUID rather than by deriving a path from the repo
directory, because that cwd-to-directory encoding is undocumented and
version-local.

### `repo`

The realpath of the directory supplied to `--repo`.

### `task_file`

The realpath of the file supplied to `--task-file`. This is the path the script
actually passed to `claude` and is the authoritative record of which file was
used, not the value the caller typed.

### `task_digest`

A SHA-256 hex digest of the task file. Its purpose is to let a reader confirm
that two rows used the same prompt without comparing the files directly. A
changed digest means the prompt changed, even if the label did not.

### `model`

The string supplied to `--model`.

### `permission_mode`

The string supplied to `--permission-mode`.

### `max_budget_usd`

The numeric value supplied to `--max-budget-usd`. Stored as a JSON number.

### `claude_version`

The output of `claude --version`, taken before the run starts. The version
affects which fields appear in the result JSON and the token content of the
system prompt. Rows from different versions describe different binaries and
belong in separate comparisons.

### `config_digest`

A SHA-256 hex digest of the concatenated contents of `~/.claude/CLAUDE.md`
and `~/.claude/settings.json`. Both files are injected into every session's
system prompt, so their contents shift the input-token count for every run.
Rows taken under different digests had different system prompts and are not
directly comparable for token purposes.

If neither file exists — as on a fresh worker VM with no `~/.claude` directory
— the digest is the SHA-256 of empty input, which is a valid and honest answer.
The `cat` calls that feed the digest are grouped in a subshell with `|| true`
so that a missing file does not kill the script via `pipefail` before the run
starts.

### `env`

An object whose keys are environment variable names and whose values record
the state of each at the start of the run. These are variables that change
where requests are routed or how the CLI behaves; they are recorded rather than
used.

`ANTHROPIC_API_KEY` and `ANTHROPIC_AUTH_TOKEN` are recorded as `"set"` or
`"unset"`, never as their actual values, because they are secrets. Either of
them being set silently reroutes the CLI off the Max subscription to the direct
Anthropic API. Such a run bills real money against a pay-per-token account,
never touches the shared rate window, and is indistinguishable from a Max run
in the result JSON. A row taken with either of these set is not comparable to
a row taken without them.

`CLAUDE_CODE_USE_BEDROCK` and `CLAUDE_CODE_USE_VERTEX` are recorded as their
literal value, or `"unset"` if absent. Either of them, when set, routes the CLI
to AWS Bedrock or GCP Vertex AI respectively, which removes the run from the
shared rate window for the same reasons.

`CLAUDE_CODE_RETRY_WATCHDOG` is recorded as its inherited value, or `"unset"`
if absent. This variable, when set, causes the CLI to retry past rate-limit
rejections, which burns through the window and hides the rate-limit responses
the spike measurements need to observe. The script records the inherited value
and then explicitly unsets the variable before the run, so the run always
executes without the watchdog regardless of the calling environment.

### `run_dir`

The absolute path to the per-run directory created for this run.

### `transcript_path`

The path to the session's conversation transcript in `~/.claude/projects/`, if
one was found by searching for a file named `<session_id>.jsonl` up to two
levels deep. If no transcript is found, this field is an empty string. A missing
transcript reads as missing rather than as an empty one; downstream tooling that
inherited this field as a silent zero would be wrong, so the distinction is
kept explicit.

### `transcript_lines`

The number of lines in the transcript file, or `0` if no transcript was found.
Zero is ambiguous on its own — it could mean the session wrote no events, or
that the file was not found — but `transcript_path` being empty and
`transcript_lines` being zero together are unambiguous.

### `exit_code`

The exit code from `claude`. A non-zero value does not necessarily mean the
task failed; it may mean the run hit its budget ceiling, was interrupted, or
encountered an API error. The `is_error`, `subtype`, and `api_error_status`
fields carry more detail.

### `wall_seconds`

The elapsed time in seconds between the two `date +%s` calls that bracket the
`claude` invocation. This measures wall clock time from just before the process
starts to just after it exits, including any time the CLI spent deliberating
before issuing API requests. It does not include the pre-run or post-run window
polls.

### `is_error`

Lifted from `.is_error` in the result JSON. `true` when the CLI reported an
error condition, `false` otherwise, and `null` when the result JSON was not an
object — for example because the CLI wrote nothing or wrote non-JSON output. A
`null` here alongside a non-zero `exit_code` usually means the CLI crashed
before producing structured output.

### `subtype`

Lifted from `.subtype` in the result JSON. The CLI uses this field to
distinguish different kinds of error result; the observed value is
`"api_error"`. `null` when the result was not a JSON object, or when the field
was absent from an otherwise valid result.

### `stop_reason`

Lifted from `.stop_reason` in the result JSON. Reports why the session ended:
normal completion, a budget ceiling, a rate limit, or other causes.

### `terminal_reason`

Lifted from `.terminal_reason` in the result JSON. A secondary categorisation
of how the session ended, distinct from `stop_reason` in ways that are specific
to the CLI's internal state machine.

### `api_error_status`

Lifted from `.api_error_status` in the result JSON. When the session ended
because of an API error, this field carries the HTTP status code of that error.
`null` when absent from the result or when the result was not a JSON object.
A `null` on a run where `is_error` is `true` and `subtype` is `"api_error"`
typically means the CLI version predates the field.

### `num_turns`

Lifted from `.num_turns` in the result JSON. The number of agentic turns the
session completed.

### `usage`

Lifted from `.usage` in the result JSON. An object reporting aggregate token
counts for the session. `null` when absent from the result or when the result
was not a JSON object. A missing `usage` on a completed run may indicate a CLI
version that did not emit the field.

### `model_usage`

Lifted from `.modelUsage` in the result JSON (note the camelCase key in the
source). An object reporting per-model token breakdowns for sessions that used
more than one model. `null` when absent from the result or when the result was
not a JSON object.

### `total_cost_usd`

Lifted from `.total_cost_usd` in the result JSON. The CLI's own accounting of
notional cost for the session. Compare against `max_budget_usd` to determine
whether the session was cut short by the budget ceiling.

### `window_before`

The full JSON snapshot returned by `spike-window` just before the `claude`
invocation. The snapshot is an object with `polled_at`, `token_source`, `error`,
`five_hour`, `seven_day`, and the raw endpoint response under `raw`. The `error`
key is `null` on a usable reading and a string on a failed one. When the poll
fails or returns something other than a JSON object, this field is a diagnostic
object of the form `{error: "spike-window produced no snapshot", stderr: "..."}`
carrying the poller's own stderr output. The distinction matters because a
worker holding no OAuth token and a worker with no route to the API fail
identically at the level of the exit code.

### `window_after`

The same snapshot taken immediately after `claude` exits. The same error-object
form applies when this poll fails.

### `window_delta`

An object with two keys, `five_hour` and `seven_day`. Each holds the difference
in `utilization` between the post-run and pre-run snapshots for that window. A
positive number means the run consumed utilization; zero is possible for a very
short run. Each key is computed independently and can be `null` without
affecting the other. The conditions under which a null is returned are described
in the next section.

### `raw`

The complete result JSON from the CLI, compacted to one line. If the CLI's
output was not a valid JSON object — because it wrote nothing, a JSON array, or
non-JSON bytes — the script wraps the raw bytes as `{"unparsed": "..."}` rather
than dropping the row. This ensures that the fields lifted from the result
(`is_error`, `subtype`, `usage`, and so on) return `null` from `jq` rather
than causing an error that would lose the row from the ledger entirely. The
`unparsed` form makes the anomaly visible without sacrificing the row.

## When `window_delta` is null

The delta computation runs in a `jq` process after the run. Both values can
be `null` independently, and each null is a deliberate refusal to report a
number rather than a measurement error.

If the `five_hour` or `seven_day` entry in either snapshot is not a JSON
object — because the poll failed, or because the endpoint's schema changed —
the script cannot safely reach into it for `resets_at` or `utilization`.
Rather than let `jq` raise an uncaught error and lose the entire ledger row
for a run whose allowance is already spent, every branch of the computation is
guarded down to a type check and returns null on any unexpected type.

If `resets_at` cannot be parsed as a timestamp from either snapshot — because
it is absent, null, or in a format the normalisation cannot handle — the result
is null. The normalisation strips sub-second precision and the `+00:00` offset
before calling `fromdateiso8601`, so a changed timestamp format costs the delta
rather than corrupting the row.

If the absolute difference between the two `resets_at` values exceeds 120
seconds, the script treats the window as having reset between the polls and
refuses to report a delta. A window that resets restarts its `utilization`
counter near zero, which makes the arithmetic produce a large negative number
that looks as though the run handed tokens back. The 120-second threshold is
not arbitrary: the endpoint stamps `resets_at` per request, to the microsecond,
so two polls of an unmoved window report timestamps a fraction of a second
apart, while a genuine reset moves the timestamp by five hours. A run that
straddles a window boundary loses its delta rather than being attributed a
fabricated reading. The guard is on the absolute difference rather than on the
sign, so a small run that happened to straddle the boundary is also excluded,
not read as valid.

If `utilization` is not a JSON number in either snapshot, the computation
returns null rather than propagating a type error.

If the `jq` process itself fails for any other reason, the fallback is
`{"five_hour": null, "seven_day": null}`, ensuring the ledger row is still
written.

## Environment variables that make a row incomparable

The five variables in the `env` object are recorded precisely because their
presence makes a row incomparable to rows taken without them.

`ANTHROPIC_API_KEY` and `ANTHROPIC_AUTH_TOKEN`, when set, route the CLI to the
direct Anthropic API. Such a run bills real money against a pay-per-token
account rather than drawing from the Max subscription's rate window. The
`window_before` and `window_after` snapshots will show no change in
utilization, and `total_cost_usd` reflects direct API pricing rather than the
notional cost the Max plan computes internally. There is no field in the result
JSON that distinguishes these two cases; the only signal is the `env` object in
the ledger row.

`CLAUDE_CODE_USE_BEDROCK` and `CLAUDE_CODE_USE_VERTEX` route the CLI to AWS
Bedrock or GCP Vertex AI. Both remove the run from the shared rate window for
the same reasons.

`CLAUDE_CODE_RETRY_WATCHDOG` is actively unset by the script before the run,
and its inherited value is recorded so a reader can see that the watchdog was
active in the calling environment. The watchdog causes the CLI to retry
silently past rate-limit rejections, burning through rate-window allowance
without ever surfacing the rejection in the result JSON. The spike measurements
need to observe those rejections — they are the signal that window capacity can
limit parallelism — so the script removes the watchdog unconditionally and
records what it found.

## Failure modes

**Task file missing or empty.** The script checks for the file's existence and
non-zero size before starting any other work, including the window poll and run
directory creation. A missing file exits with code 2 and writes nothing to the
ledger. An empty file does the same; passing an empty string to `claude --print`
causes the CLI to fall through to reading stdin, hanging the unattended run
indefinitely.

**Repo directory missing.** The script checks that `--repo` names an existing
directory and exits with code 2 before starting the run if it does not. Like
the task file check, this happens before any artifacts are written.

**Window poll fails.** `spike-window` is invoked inside a subshell whose exit
status is suppressed with `|| true`. If the poller exits non-zero, or if its
output is not a JSON object, `poll_window` captures its stderr and wraps both
into a diagnostic object: `{error: "spike-window produced no snapshot", stderr:
"..."}`. This object becomes `window_before` or `window_after` in the row. The
run is not interrupted: it has already spent — or will spend — allowance that
no retry gives back, and a missing window reading is a gap in the calibration
rather than a reason to skip work that cannot be undone.

**Result JSON is not an object.** The script tests the result file with
`jq -e 'type == "object"'` after the run. If this fails — because the CLI
wrote no output, a JSON array or string, or non-JSON bytes — the raw content is
captured as `{"unparsed": "..."}`. The fields lifted from the result
(`is_error`, `subtype`, `usage`, `model_usage`, and so on) will all be `null`.
The row is still written; `exit_code` and `run_dir/stderr.log` are the primary
diagnostics in this case.

## The run directory

For each run the script creates a directory at
`<out-dir>/runs/<timestamp>-<session_id>/` before any other work begins. Four
files may be present after the run completes.

`result.json` is the verbatim stdout from `claude --output-format json`. If the
CLI exited without writing valid JSON, this file will exist but will be empty or
hold non-JSON bytes. The row's `raw` field is derived from this file.

`stderr.log` is the stderr from the `claude` invocation. When the CLI exits
with a non-zero code and `is_error` is `null` — meaning the result was not a
JSON object — this file is where to look first.

`transcript.jsonl` is a copy of the session's conversation transcript from
`~/.claude/projects/`, located by searching for `<session_id>.jsonl`. This file
is present only when the CLI wrote a transcript and the search found it. The
copy is made immediately after the run so the transcript is preserved alongside
the other run artifacts even if the source is later rotated or deleted.

`row.json` is the complete ledger row for this run, as a single-line JSON
object. The ledger at `<out-dir>/ledger.jsonl` is built by appending this file
under a `flock` lock. Rows run to several kilobytes, so a bare append without
the lock would interleave bytes from concurrent runs and corrupt the ledger.
Every row also survives in its own run directory, so a damaged ledger can be
rebuilt from the `row.json` files without re-running any tasks.
