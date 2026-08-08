# S1 — Burn and ceiling

**Status:** protocol written · pre-run · 2026-07-25

S1 settles A1 and A2 from [risks-and-spikes.md](../product-manager/archive/2026-08-04-risks-and-spikes.md):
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

Runs go through the [worker VM](../developer/worker-vm.md), which needs the task file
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

## The window, and what exhausted it

A four-worker batch of s1-03 ended with three runs returning
`api_error_status` 429. The obvious reading, that four is past what the token
sustains, is wrong on the evidence.

### A3 is refuted

The rejection carries no machine-readable reset. The entire raw payload is
`api_error_status`, `duration_api_ms`, `duration_ms`, `fast_mode_state`,
`is_error`, `modelUsage`, `num_turns`, `permission_denials`, `result`,
`session_id`, `stop_reason`, `subtype`, `terminal_reason`, `total_cost_usd`,
`type`, `usage` and `uuid`. The reset time appears once, inside the prose of
`result`:

```
You've hit your limit · resets 6:50am (UTC)
```

A clock time, no date, no offset, no field. Detection is machine-readable
through `api_error_status`; scheduling is not. A governor that wants to know
when to resume has to scrape that sentence, which is the fragile-scraper
outcome the register listed under A7, arriving early and against a different
assumption.

### The limit was cumulative, not a width cap

Three lines of evidence say four workers was not the cause. The message names
an exhausted allowance and a reset, rather than reporting a throttle.
`conc2-1` ran all the way to a normal completion inside the same batch, which a
concurrency ceiling would not permit. And the same task at three workers ran
clean 80 minutes earlier, when cumulative output for the window stood at
375,078 tokens rather than 442,077.

Everything since 03:00 UTC fell inside one window that reset at 06:50. It
absorbed 442,077 output tokens and 5.2 million cache reads before the next
batch tipped it over. That is A2's first hard number for the 5x tier, and A1
remains refuted at three and untested at four.

### Two sessions thought themselves to death

`conc2-3` and `conc2-4` are why the window emptied when it did. Each made one
tool call, then emitted three consecutive responses that hit the 32,000 output
ceiling containing nothing but `thinking` blocks: no text, no tool use, no
progress. Between them they spent 192,256 output tokens and produced two tool
calls.

The pattern tracks the task rather than the concurrency. Across every run
recorded, s1-01, s1-02 and s1-04 produced no maxed-out response at all, while
every run of s1-03 produced between one and three, alone or in a batch. s1-03
asks for seven test cases under two constraints that pull against each other,
and something about that shape sends the model into unbounded deliberation.

[risks-and-spikes.md](../product-manager/archive/2026-08-04-risks-and-spikes.md) treats "loop until the allowance
is gone" as a contained risk on the grounds that workers are disposable and
every result lands as a reviewable branch. Containment held for the repository and
the machine. It did nothing for the allowance, which is shared, and which two
sessions drained by 40% of a window between them without producing a line of
code. A per-job output ceiling belongs in the MVP, ahead of the governor: it
needs no rate-limit intelligence, and it bounds the damage a single runaway
session can do to every other worker.

## The spend ceiling holds, with a gap

`--max-budget-usd` was measured against a 5-cent ceiling rather than assumed,
since the CLI describes it as a limit on API spend and a subscription bills
nothing. It fires:

```
subtype: "error_max_budget_usd"   exit 1   1 turn   8 seconds
max_budget_usd: 0.05   total_cost_usd: 0.0760845
```

Three things follow.

The signal is machine-readable, and it is `subtype`, which had until now
reported only response shape. `terminal_reason` stayed null, so a governor
reads `subtype` for this and `api_error_status` for a rate limit.

The check runs between turns, not inside one. The run stopped having spent 52%
more than its ceiling allowed. The overshoot is bounded by whatever one
response can cost, and a response can reach 32,000 output tokens, so a ceiling
only constrains a runaway if it sits below the cost of a few maximal responses.
Against the two sessions that emptied a window, a $1 ceiling would have stopped
the third such response and saved nothing; a 50-cent ceiling would have stopped
the first and saved two thirds.

A stopped run reports its top-level `usage` as all zeros while `modelUsage`
still carries the real figures, 313 output tokens and 18,758 of cache creation
here. Anything reading `usage` treats the run as free. The batch report was
filtering on that field and dropped such runs out of the batch entirely, so a
run stopped by its ceiling went uncounted rather than reported.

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

### s1-04 — correct that bug

The fix went back through a worker rather than being applied by hand, to find
out whether a defect report lands as well as a build task does. It did. The
session reproduced the result JSON's token counts to the digit on a real
transcript while leaving the `tool_use` count un-deduplicated, which were the
two constraints the task deliberately set against each other.

| | s1-01 (build it) | s1-04 (fix a named defect) |
|---|---|---|
| wall seconds | 302 | 166 |
| turns | 26 | 23 |
| sonnet output | 11,710 | 8,419 |
| sonnet cache read | 843,842 | 556,704 |
| haiku output | 5,525 | 19 |
| notional USD | 0.631 | 0.369 |

A precise ticket cost 58% of an open build task, and the saving came from
neither fewer turns nor less writing. Turns barely moved. Cache reads per turn
fell from 32.5k to 24.2k, and haiku output collapsed by a factor of 290.

That points at context size per turn as the cost driver rather than turn count,
and at exploration as what a good ticket removes. A task that has to work out
what to change re-reads more per turn and delegates more to the cheap model
than one told what to change and where.

The MVP depends on the second shape, since a delegated ticket arrives already
specified.

### s1-02 — build the ledger report, and what three shapes cost

s1-02 asked for a reporting tool over an existing data format. It committed 135
lines that handle every case the task named, verified afterwards against a
ledger assembled from the 401 rows the earlier failed runs left behind.

| | s1-01 build | s1-04 fix | s1-02 build tool |
|---|---|---|---|
| turns | 26 | 23 | 23 |
| output | 11,710 | 8,419 | 29,907 |
| cache read | 843,842 | 556,704 | 943,568 |
| cache read per turn | 32,455 | 24,205 | 41,025 |
| haiku output | 5,525 | 19 | 2,253 |
| lines committed | 50 | 9 | 135 |
| notional USD | 0.631 | 0.369 | 0.946 |

Turn count is almost constant across all three, at 26, 23 and 23, while cost
varies by a factor of 2.6. Whatever a governor budgets against, it is not
turns.

The two build tasks landed within 5% of each other on output tokens per line
committed, at 234 and 222. If that ratio holds across more runs it is the
estimator worth having, since lines of expected change is something a ticket
can carry and token burn is not.

Cache reads per turn track how much the session had to hold in view: lowest for
the fix that named its own diagnosis, highest for the tool with the longest
specification. Both numbers move with the task text rather than with the work.

### conc1 — three sessions at once

Three workers ran s1-03, the test-suite task, against one token, overlapping
for 1345 seconds. Every run finished clean and no row carried a 429.

| | s1-01 solo | s1-04 solo | s1-02 solo | conc1-1 | conc1-2 | conc1-3 |
|---|---|---|---|---|---|---|
| turns | 26 | 23 | 23 | 20 | 8 | 12 |
| output | 11,710 | 8,419 | 29,907 | 102,764 | 101,243 | 121,035 |
| API ms | 299,675 | 163,902 | 520,217 | 1,344,876 | 1,472,508 | 1,861,653 |
| ms per output token | 25.6 | 19.5 | 17.4 | **13.1** | **14.5** | **15.4** |

API milliseconds per turn ran five to fifteen times the solo figures, which
looks like a throttle until the output column is read: these runs emitted three
to ten times as many tokens. Per output token, the concurrent runs were the
fastest recorded. Nothing here slowed down.

Two reasons that comparison is weaker than it looks. Milliseconds per output
token folds per-turn overhead in with generation rate, and the concurrent runs
emitted 5,138 to 12,655 tokens per turn against 366 to 1,300 solo, so their
overhead is spread across far more tokens. It also crosses tasks: no solo run
of s1-03 exists, which the batch report said at the time. Both biases flatter
the concurrent runs, and both would have to be large to reverse a result that
points the wrong way for a throttle.

### s1-03 solo, and a cost model that settles it

Running s1-03 alone removed the cross-task confound. It took 25 turns, 66,999
output tokens and 1,071,837 API milliseconds, at 16.0 ms per output token
against the concurrent mean of 14.34, so the concurrent runs come out 0.9x the
solo figure.

That comparison still leans on the per-turn overhead being small, since the
solo run spent 25 turns producing 2,680 tokens each while the concurrent runs
produced 5,138 to 12,655. Subtracting an assumed fixed overhead per turn and
recomputing shows where the reading would change: at 0 to 6 seconds per turn
the concurrent runs stay level or faster, and only past about 9 seconds do they
look throttled.

Fitting the four solo runs settles which side of that line reality sits on:

```
api_ms = 3,480 x turns + 14.72 x output_tokens
```

3.5 seconds of overhead per turn, well inside the range where the result holds.
Predicting each concurrent run from that model gives 0.85x, 0.97x and 1.02x of
its actual API time, and 0.95x combined. Three concurrent sessions behaved
within noise of three sequential ones.

**A1 is refuted at width three.** Parallelism on the 5x tier was not capped by
the token's rate window at three workers, so the constraint that shaped the
original design does not bind at the scale the MVP needs. Whether it binds at
four, or at three sustained for hours rather than 22 minutes, is unmeasured,
and both are cheap to test now.

The fitted model is the more useful artifact. It costs a run in turns and
output tokens, both of which a finished job reports, and it predicts held
across a 2.5x spread in turns and a 12x spread in output. That is what a
governor can budget against, unlike turn count or lines committed.

A2 gains its first real datum. Three sessions consumed 325,042 output tokens,
1,678,403 cache reads and 159,506 cache creations inside about 33 minutes
without tripping anything.

### The tokens-per-line estimator is looser than two points suggested

Adding the three concurrent runs to the two earlier build tasks gives 234, 222,
257, 278 and 363 output tokens per line committed. The tight pair was a
coincidence of sample size. The ratio is real enough to bound a task but too
loose to schedule against.

The same task run three times took 8, 12 and 20 turns and produced 333, 364 and
400 lines. Turn count varies by a factor of 2.5 across identical work, which is
a second reason no governor should budget against it.

All three sessions wrote a passing test suite for `spike-run`, 35, 27 and 7
assertions respectively, and all three independently confirm the lock on the
ledger append holds under twenty concurrent writers.
