# S1 — Burn and ceiling

**Status:** closed · A1 and A2 answered, A3 refuted · runs through 2026-08-04

S1 asked two things from
[the archived register](../product-manager/archive/2026-08-04-risks-and-spikes.md):
whether the token's rate window caps parallelism ahead of the worker count, and
whether a real coding task's burn fits the Max allowance at hobby cadence. It
ran barbarosa's own backlog through headless `claude -p`, on an account
reporting `rateLimitTier: default_claude_max_5x`, until the rate limit tripped.

How a run is made and what a ledger row carries are in
[spike-run.md](../developer/spike-run.md) and [worker.md](../developer/worker.md).

## What it settled

**A1 is refuted at width three.** Three concurrent sessions behaved within noise
of three sequential ones — 0.95 of the time a fitted solo model predicts. The
rate window did not cap parallelism at the scale the MVP needs. Whether it binds
at four, or at three sustained for hours rather than 22 minutes, is unmeasured.

The fitted model is the more useful artifact:

```
api_ms = 3,480 x turns + 14.72 x output_tokens
```

It costs a run in two things a finished job already reports, and it held across
a 2.5x spread in turns and a 12x spread in output.

**A2 gained its first hard number.** One window absorbed 442,077 output tokens
and 5.2 million cache reads before the next batch tipped it over.

**A3 is refuted.** A rate-limit rejection carries no machine-readable reset. The
whole payload holds nothing for it, and the reset appears once, inside the prose
of `result`:

```
You've hit your limit · resets 6:50am (UTC)
```

A clock time, no date, no offset, no field. Detection is machine-readable
through `api_error_status`; scheduling is not. This mattered less than it looked
at the time — [allowance.md](../developer/allowance.md) later found an
endpoint that reports the reset *before* a job is dispatched, rather than after
one has been refused.

## What emptied the window

Four workers running the test-suite task ended with three 429s. The obvious
reading — that four workers is past what the token sustains — is wrong on the
evidence. One run in the same batch completed normally, which a concurrency
ceiling would not permit, and the same task at three workers ran clean 80
minutes earlier when cumulative output stood at 375,078 tokens rather than
442,077. The limit was cumulative.

What actually drained it was two sessions deliberating themselves to death.
`conc2-3` and `conc2-4` each made one tool call, then emitted three consecutive
responses that hit the 32,000-token output ceiling containing nothing but
`thinking` blocks — no text, no tool use, no progress. Between them they spent
192,256 output tokens and produced two tool calls.

The pattern tracks the task rather than the concurrency. Across every run
recorded, `s1-01`, `s1-02` and `s1-04` produced no maxed-out response at all,
while every run of `s1-03` produced between one and three, alone or in a batch.
`s1-03` asks for seven test cases under two constraints that pull against each
other.

**This is why a per-job output ceiling belongs ahead of the governor.** The
containment argument of the day — workers are disposable, every result lands as
a reviewable branch — held for the repository and the machine and did nothing
for the allowance, which is shared. Two sessions drained 40% of a window between
them without producing a line of code. An output ceiling needs no rate-limit
intelligence and bounds what one runaway session costs every other worker.

## The spend ceiling holds, with a gap

`--max-budget-usd` was measured against a 5-cent ceiling rather than assumed,
since the CLI describes it as a limit on API spend and a subscription bills
nothing. It fires:

```
subtype: "error_max_budget_usd"   exit 1   1 turn   8 seconds
max_budget_usd: 0.05   total_cost_usd: 0.0760845
```

Three things follow.

**The signal is `subtype`**, which had until then reported only response shape.
`terminal_reason` stayed null. A governor reads `subtype` for a ceiling and
`api_error_status` for a rate limit.

**The check runs between turns, not inside one.** That run stopped having spent
52% more than its ceiling allowed. The overshoot is bounded by whatever a single
response can cost, and a response can reach 32,000 output tokens — so a ceiling
constrains a runaway only if it sits below the cost of a few maximal responses.
Against the two sessions that emptied a window, a $1 ceiling would have stopped
the third such response and saved nothing; 50 cents would have stopped the first
and saved two thirds.

**A stopped run reports its top-level `usage` as all zeros** while `modelUsage`
still carries the real figures. Anything reading `usage` treats the run as free,
and the batch report was doing exactly that — dropping ceiling-stopped runs out
of the batch rather than reporting them.

## What a job's cost tracks

Not turns. The same task run three times took 8, 12 and 20 turns and produced
333, 364 and 400 lines. Turn count varies by a factor of 2.5 across identical
work.

| | `s1-01` build | `s1-04` fix a named defect | `s1-02` build a tool |
|---|---|---|---|
| turns | 26 | 23 | 23 |
| output | 11,710 | 8,419 | 29,907 |
| cache read | 843,842 | 556,704 | 943,568 |
| cache read per turn | 32,455 | 24,205 | 41,025 |
| haiku output | 5,525 | 19 | 2,253 |
| lines committed | 50 | 9 | 135 |
| notional USD | 0.631 | 0.369 | 0.946 |

Turn count is almost constant across all three while cost varies by 2.6. What
moves with cost is cache reads per turn — how much the session had to hold in
view. It is lowest for the fix that named its own diagnosis and highest for the
tool with the longest specification, so both track the task text rather than the
work.

A precise ticket cost 58% of an open build task, and the saving came from
neither fewer turns nor less writing. Cache reads per turn fell by a quarter and
haiku output collapsed by a factor of 290. Exploration is what a good ticket
removes, and a delegated ticket arrives already specified.

**Output tokens per line committed is too loose to schedule against.** Five runs
give 234, 222, 257, 278 and 363. The tight first pair was a coincidence of
sample size.

## Two things it settled about reading transcripts

**Summing `.message.usage` across assistant lines overcounts by roughly 2.5x.**
One API response occupies several transcript lines, one per content block, and
each repeats the same `usage` object. One run had 47 assistant lines carrying 26
distinct `requestId` values, and 26 is exactly `num_turns`. Deduplicating by
`requestId` reproduces the result JSON's output token count to the digit.

**The transcript misses whatever runs outside the main loop.** It holds nothing
for the haiku calls that `modelUsage` records, and `isSidechain` is false
throughout. That makes `modelUsage` the authoritative total and the transcript a
source for per-turn shape.

## The concurrency evidence

Three workers ran the same task against one token, overlapping for 1,345
seconds. Every run finished clean and no row carried a 429.

| | `s1-01` solo | `s1-04` solo | `s1-02` solo | `conc1-1` | `conc1-2` | `conc1-3` |
|---|---|---|---|---|---|---|
| turns | 26 | 23 | 23 | 20 | 8 | 12 |
| output | 11,710 | 8,419 | 29,907 | 102,764 | 101,243 | 121,035 |
| API ms | 299,675 | 163,902 | 520,217 | 1,344,876 | 1,472,508 | 1,861,653 |
| ms per output token | 25.6 | 19.5 | 17.4 | **13.1** | **14.5** | **15.4** |

API milliseconds per turn ran five to fifteen times the solo figures, which
looks like a throttle until the output column is read: the concurrent runs
emitted three to ten times as many tokens. Per output token they were the
fastest recorded.

That comparison crosses tasks, so a solo run of the same task followed: 25
turns, 66,999 output tokens, 1,071,837 API milliseconds, or 16.0 ms per output
token against the concurrent mean of 14.34. Fitting the four solo runs produced
the model above, and predicting each concurrent run from it gives 0.85x, 0.97x
and 1.02x of actual — 0.95x combined.

All three sessions also independently confirmed that the lock on the ledger
append holds under twenty concurrent writers.
