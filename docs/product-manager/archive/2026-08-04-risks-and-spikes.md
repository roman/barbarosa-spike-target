# barbarosa — Assumptions, Risks & Spike Plan

**Status:** spike phase closed 2026-08-04 · see [the closure](#the-phase-is-closed--2026-08-04)

barbarosa runs a pool of workers that all share one Max subscription token.
The biggest open question is whether that works at all: the token has a
rate-limit ceiling, and I don't know where it is. Before committing to an
MVP the ceiling might not support, I want to resolve that unknown and a few
others.

Each unknown is resolved by a spike run against a real barbarosa development
task, so the numbers reflect real work. The unknowns are empirical; only
running Claude answers them. The remaining design questions, the job state
model and the MCP tool contract, are settled on paper once the spikes report
back.

## The unknowns, ranked worst-first

| ID | Assumption                                                                     | Why it matters                                                    | If it's wrong                                                                                                                 | Spike |
|----|--------------------------------------------------------------------------------|-------------------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------|-------|
| A1 | Parallelism is capped by the token's rate window rather than the VM count      | Decides whether a pool is worth building                          | The pool adds little throughput; effective concurrency stays low, so the design should optimize for isolation over throughput | S1    |
| A2 | A real coding task's token burn fits the Max allowance at hobby cadence        | Decides whether Max is a viable backend                           | Max saturates within the hour, and the project needs metered billing                                                          | S1    |
| A3 | A rate-limit hit reports a machine-readable reset time                         | The governor needs to know when it can resume                     | The governor can only guess and back off, wasting round-trips and allowance                                                   | S2    |
| A4 | A session is portable across workers when HOME and the repo path match         | Resume and fork depend on moving transcript files between workers | Sessions are stuck to their origin VM; destroying a worker orphans them                                                       | S3    |
| A5 | `--fork-session` branches a session without changing the original              | The analytics-fork pattern depends on a non-destructive branch    | Analysis corrupts the run it analyzes, and forking is unusable                                                                | S3    |
| A6 | Credentials piped over SSH stdin stay off argv and disk and survive disconnect | The security model depends on secrets never resting on the worker | The token leaks into `ps` or a file, breaking the disposable-worker premise                                                   | S4    |
| A7 | The transcript JSONL is stable enough to compute usage analytics               | The governor and the analytics feature both read it               | Analytics needs a fragile scraper that breaks on Claude Code updates                                                          | S5    |

## Where the register stands

Measured against real runs; the numbers are in
[spk01-burn-and-ceiling.md](../../spikes/spk01-burn-and-ceiling.md).

| ID | Status |
|----|--------|
| A1 | **Refuted at three workers.** Three concurrent sessions cost 0.95x what a fitted solo model predicts. Untested at four, since the four-worker batch was cut short by an exhausted window rather than by a concurrency cap. |
| A2 | **Held, and priced.** The five-hour window holds about $20 of the notional cost the CLI already reports, measured across six runs spanning a factor of five in token mix. A job of the shape this project runs costs $0.4–$1.1, so a window holds roughly twenty to fifty of them, and `--max-budget-usd` bounds window consumption rather than merely token spend. [allowance.md](../../developer/allowance.md) carries the table and the caveats. |
| A3 | **Refuted.** The rejection carries no reset field. The time appears only inside the prose of `result`, as a clock time with no date or offset. |
| A4, A5 | Untested. Both still need the session-portability spike. |
| A6 | **Held, audited on a live worker.** Mid-job, the token appears in no process's arguments and in no file under `/home`, `/root`, `/tmp`, `/var/tmp` or `/etc`; it appears in two process environments, which is the channel it is delivered through, and the guest writes no credentials file. The job also survives its connection: killing the wrapper with SIGKILL left `spike-run` running in its own session, and `spike-sandbox --attach` rejoined it and collected the result. |
| A7 | **Answered.** Transcripts carry usage reliably once responses are deduplicated by `requestId`, since one response spans several lines that each repeat the same `usage`. They omit whatever runs outside the main loop, so `modelUsage` remains authoritative. |

A1 falling over changes what the MVP should build first. The governor was
ranked above the pool because the window was assumed to cap parallelism; at the
widths this project cares about, it does not. What did bite was a single
session emitting 96,000 output tokens of unbroken deliberation, so a per-job
ceiling outranks both.

That ceiling turned out to exist already. `--max-budget-usd` is required on
every run, and since the window charges close to what the price list charges,
capping notional spend caps window consumption too. The instrument the register
asked for was in place before anyone understood what it protected.

## The spikes

Five spikes, ordered so each feeds the next. S1, S2, and S5 need only my
laptop and the Max token, so they run first. S3 and S4 need a provisioned
droplet: S3 wants two HOME environments (two droplets, or two users on one
box), and S4 needs an SSH target. Standing up a minimal NixOS droplet is a
prerequisite for those two, not part of them.

- **S1 — Burn and ceiling.** Run several real barbarosa tasks by hand with
  `claude -p --output-format json`. Record input, output, and cache-read
  tokens per task, and keep going until the limit trips. Answers A1 and A2:
  what a task costs, and how many run before the limit.
- **S2 — Hitting the limit.** Exhaust the window on purpose and capture what
  headless returns: status, reset timestamp, `retry-after`. Answers A3: the
  signal the governor reads to schedule its next attempt.
- **S3 — Moving a session.** Start a session on VM-A, copy its transcript to
  VM-B with a matching HOME and repo path, `--resume` it, then
  `--resume --fork-session` and check the original file is untouched. Answers
  A4 and A5: whether standardization makes sessions portable and forks safe.
- **S4 — Injecting a secret.** Run the stdin-pipe plus `nohup` pattern end to
  end on one VM. Check the token is absent from `ps` and disk, and that the
  job outlives the SSH connection. Answers A6.
- **S5 — Parsing a transcript.** Take a real transcript from S1 and compute
  per-turn usage, tool-call counts, and wall time from the JSONL. Answers A7,
  and gives the first draft of the analytics parser.

## Scope of the spikes

Everything runs against one pinned Claude Code version. The pool,
concurrency, and cross-version resume are out of scope; a single throwaway
droplet (two users for S3) covers what needs a VM.

## Exit criteria

The spike phase is done when I can state, in numbers and observed behavior:

1. What a real task costs, and how many run before the limit trips (S1).
2. The signal the governor reads to resume (S2).
3. Whether sessions move across standardized workers (S3).
4. That credential injection leaks nothing and survives disconnect (S4).
5. That analytics can be computed from a raw transcript (S5).

Once those are answered, the job state model and the MCP tool contract can be
written against measured behavior.

## The phase is closed · 2026-08-04

Four of the five are answered and the fifth is deferred rather than open.

| # | Criterion | Status |
|---|---|---|
| 1 | Task cost, and how many fit | **Answered.** A window holds about $20 of notional cost; a job of this project's shape costs $0.4–$1.1. |
| 2 | The signal the governor resumes on | **Answered.** `resets_at` from the usage endpoint, read before dispatch and accurate to the minute. Not the 429, which carries nothing machine-readable. |
| 3 | Sessions moving across workers | **Deferred.** Untested. The MVP excludes resume and fork, so nothing depends on it yet. |
| 4 | Credential safety and surviving disconnect | **Answered.** Audited on a live worker, and a job outlives a `SIGKILL`ed wrapper. |
| 5 | Analytics from a raw transcript | **Answered.** Deduplicate by `requestId`; `modelUsage` is authoritative. |

Criterion 3 is the one to reopen deliberately. It gates resume and fork, and the
temptation when those are built will be to assume portability works because
everything else did. Nothing here supports that assumption either way.

One measurement continues past the phase. The seven-day window is the active
limit on this account and remains unsized, because no single job moves it enough
to measure. `scripts/spike-weekly.sh` accumulates the readings that will size it,
and it needs elapsed days rather than another experiment. It blocks nothing: the
MVP records usage without gating on it, and the governor is the increment after.

What the phase produced, beyond the answers, is a measurement harness that is
itself the dogfooding workload — every spike task was a real barbarosa change,
and the branches merged.

## A boundary, not a spike: agent blast radius

An unsupervised `claude -p` session can misbehave: trash a repo, loop until
the allowance is gone, or run on a compromised worker. barbarosa contains
this by design. Workers are disposable, every result lands as a branch I
review before it merges, and one run can only affect one repo on one
throwaway VM. If that containment weakens (auto-merge, shared workers, or
secrets that outlive a job), it becomes a real risk worth a spike.

Two of those three supports are now gone. The paragraph above is kept as
written, because it records what the containment rested on before the job
model was worked out.

### The containment weakened · 2026-08-07

Storming out the job model removed both of the structural supports, and it
did so for reasons that have nothing to do with security. Neither change was
made carelessly, but neither was made with this paragraph in view either,
which is why it is worth writing down before the code exists.

**Workers are no longer disposable.** They are pooled and reused, and they
keep cached clones between jobs so that a run does not pay for a full fetch
over a WAN every time. A worker that survives its job accumulates state,
which is the opposite of what "throwaway VM" promised. What replaces the
guarantee is narrower: one run per worker at a time, and a workspace that is
a fresh directory named for the run. The working trees are clean because
nothing was there, not because anything cleaned them.

**A run is no longer confined to one repository.** A job names a workspace,
which is a set of repositories, and the session may clone others it
discovers it needs mid-run. Pre-declaring the set as a permission boundary
was considered and rejected: it makes the worker markedly less capable than
the laptop it stands in for, and the point of the system is that it feels
like the same environment running while I sleep.

The answer is to constrain the operation rather than the repository. Reads
anywhere I can read. Writes that cannot force-push, cannot delete, and land
only on branches under a namespace the job owns. That keeps the one support
still standing — nothing merges without me reading it — and stops a
misbehaving session from destroying work that is already mine.

**Secrets outliving a job is still a choice, and I am keeping it.** Nothing
about pooling forces a credential to persist. The subscription token is
piped over stdin per run and lives only in process memory, which is what A6
audited. A push credential can be delivered the same way, loaded into a
per-run `ssh-agent`, and die with the run. It does not inherit A6's property
by being similar; it inherits it by being delivered the same way and
audited the same way. That is a claim to test, not to assume.

## A boundary, not a spike: Terms of Service

Whether unsupervised, machine-driven use of a personal Max subscription is
allowed is a policy question, so no spike settles it. The posture I am
building on is single-user, single-account, self-serving, and hobby-scale,
which is what `claude -p` and `claude setup-token` are built to support. The
concern is shape rather than volume: if barbarosa drifts toward always-on
saturation, multiple accounts, or output consumed by anyone but me, stop and
re-read the current Usage Policy and Consumer Terms before continuing.
