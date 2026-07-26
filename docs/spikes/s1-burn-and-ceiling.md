# S1 — Burn and ceiling

**Status:** protocol written · pre-run · 2026-07-25

S1 settles A1 and A2 from [risks-and-spikes.md](../risks-and-spikes.md):
whether the token's rate window caps parallelism ahead of the VM count, and
whether a real coding task's burn fits the Max allowance at hobby cadence. A
laptop and the Max token are the whole setup.

Run real barbarosa development tasks through headless `claude -p`, record what
each one costs, and keep going until the rate limit trips. The tasks come from
barbarosa's own backlog, so the numbers describe the workload barbarosa will
carry.

The account this runs against reports `subscriptionType: max` and
`rateLimitTier: default_claude_max_5x`, so A2 is asking whether the 5x tier
sustains hobby cadence. Both fields sit in `~/.claude/.credentials.json` under
`claudeAiOauth`.

## Running one task

Runs go through the [worker VM](../worker-vm.md), which needs the task file
committed and `CLAUDE_CODE_OAUTH_TOKEN` exported:

```
nix run .#spike-sandbox -- \
  --label s1-01 \
  --task-file docs/spikes/tasks/s1-01.md \
  --model sonnet \
  --permission-mode bypassPermissions
```

That seeds the repo into the VM, runs the task there, appends the ledger row on
the host, and leaves the session's commits on `spike/s1-01`. Invoke it from the
repo root; `--out-dir` defaults to `$PWD/spikes/s1`.

`spike-run`, which it wraps, takes a `--repo` and will run against a throwaway
clone on the laptop instead. The numbers come out the same, since the model
side decides burn, but `bypassPermissions` outside the VM is a grant over the
whole home directory. Point it at a clone you can lose: the session is
unsupervised and can leave the tree in any state, and a run that ends with a
wrecked checkout still produces a usable number. The harness refuses a `--repo`
that contains the output directory either way, since a session with write
access to the ledger can rewrite the measurement while the run is in flight.

Every argument is required on purpose. A row missing its model or its
permission mode cannot be compared against any other row.

## What each run writes

One row lands in `spikes/s1/ledger.jsonl`, which is committed. The raw capture
goes to `spikes/s1/runs/<run-id>/`, which is gitignored:

| File | Contents |
|------|----------|
| `result.json` | stdout of `claude -p --output-format json`, unmodified |
| `stderr.log` | stderr, where a rate-limit rejection is expected to surface |
| `transcript.jsonl` | copy of the session transcript, the input S5 parses |
| `row.json` | the ledger row, so a damaged ledger can be rebuilt |

A ledger row carries what identifies the run (`label`, `session_id`, `model`,
`permission_mode`), what it cost (`wall_seconds`, `usage`, `model_usage`,
`total_cost_usd`), how it ended (`exit_code`, `is_error`, `subtype`,
`stop_reason`, `api_error_status`), and the whole result JSON under `raw`.

Field names inside `claude -p --output-format json` carry no documented
stability guarantee, so every extraction above is best-effort and may come back
null. When one does, `raw` still holds the answer, and the extractor can be
corrected without spending allowance on a second run.

## What makes two rows comparable

Four things move the number without appearing in the result JSON, so the row
records each one.

`claude_version` and `config_digest`. Settings and the global `CLAUDE.md` are
injected into every run's system prompt, so editing them shifts the input-token
floor. Rows taken a week apart under an edited `CLAUDE.md` describe different
systems, and the digest is the only thing that says so.

`task_digest`. Task files are mutable and live in the repo, and the prompt
itself survives only in the gitignored transcript. The digest ties a committed
row to the exact text that produced it.

`env`. `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_USE_BEDROCK`,
and `CLAUDE_CODE_USE_VERTEX` each reroute the run off the Max subscription. A
rerouted run bills real money, never trips the shared window, and is otherwise
indistinguishable from a Max run — it would answer A2 with "the allowance never
ran out". Only the presence of the two secrets is recorded, never their values.

`CLAUDE_CODE_RETRY_WATCHDOG` is unset before every run. It retries past a
rate-limit rejection, which burns through the window and hides the exact
response S2 needs to read. The row records the value the environment supplied,
so a run made under a stale shell stays identifiable.

Permission mode moves the number too, but by design. A session that cannot run
commands does less work and reports lower burn. `bypassPermissions` measures a
session doing the job. A narrower mode measures a session that stopped at the
first blocked command. The mode is recorded per row so runs under different
modes never land in the same average.

## Reading the results

Cost per task comes from `model_usage`, which is keyed by concrete model id.
`usage` is cumulative across the session and rolls subagents in with the main
loop; `model` records the alias passed on the command line, which does not pin
what `sonnet` resolved to on the day.

The ceiling is whichever row first reports a rate-limit rejection in `is_error`
or `api_error_status`. Neither `exit_code` nor `subtype` will do. A smoke run
against a deliberately invalid token came back `is_error: true` with
`api_error_status: 401` and `subtype: "success"`, so `subtype` reports the
shape of the response rather than whether the work happened. A typo'd `--model`
exits non-zero in under a second and would otherwise read as the ceiling.

That run also confirms `api_error_status` carries the HTTP status through to
the row, which is the channel S2 will read a 429 from.

A1 then turns on whether the limit tripped on cumulative tokens or on elapsed
time. A2 turns on tasks completed per rolling window.

S1 is done once the limit has tripped at least once and the rows before it
cover a full window. Those values replace the placeholder text in the A1 and A2
rows of the risk register.

## Results

### s1-01 — build the transcript usage parser

Run in the worker VM on Claude Code 2.1.140 against a pristine config, with
`--model sonnet` and `bypassPermissions`. 302 seconds, 26 turns, exit 0. The
session committed a working `scripts/spike-usage.sh` and its Nix package.

| Model | in | out | cache create | cache read | notional USD |
|-------|----|-----|--------------|------------|--------------|
| `claude-sonnet-4-6` | 28 | 11,710 | 39,660 | 843,842 | 0.578 |
| `claude-haiku-4-5-20251001` | 990 | 5,525 | 14,748 | 59,093 | 0.053 |

Cache reads dominate by four orders of magnitude over fresh input, so what a
task costs is mostly a function of how many turns re-read the context rather
than how much new material it is given.

`--model sonnet` resolved to `claude-sonnet-4-6`, and a second model appeared
without being asked for. Recording the alias alone would have lost both facts.

The $0.63 is what these tokens would have cost through the metered API. Nothing
was billed; the number is useful only for comparing runs against each other.

### Two things this settles about A7

Summing `.message.usage` across assistant lines overcounts by roughly 2.5x. One
API response occupies several transcript lines, one per content block, and
every one of them repeats the same `usage` object. This run had 47 assistant
lines carrying 26 distinct `requestId` values, and 26 is exactly `num_turns`.
Deduplicating by `requestId` reproduces the result JSON's output token count to
the digit.

The transcript also holds nothing for the haiku calls that `modelUsage`
records: no assistant line carries them, and `isSidechain` is false throughout.
Transcript-derived analytics therefore undercounts whatever runs outside the
main loop, which makes `modelUsage` in the result JSON the authoritative total
and the transcript a source for per-turn shape.

`scripts/spike-usage.sh` as the session wrote it sums per line, so it carries
this bug. The run is still a valid measurement: what a task cost does not
depend on whether the code it produced was correct.
