# Reading remaining allowance

**Status:** observed working · 2026-07-26

The governor was specified as admission control: read how much of the window is
gone, and queue rather than dispatch when it is nearly spent. That needs a way
to ask how much is left, and the spike register never asked whether one exists.
It does.

```
GET https://api.anthropic.com/api/oauth/usage
Authorization: Bearer <claudeAiOauth.accessToken from ~/.claude/.credentials.json>
anthropic-beta: oauth-2025-04-20
```

```json
{
  "five_hour": { "utilization": 8.0,  "resets_at": "2026-07-26T12:50:00.630568+00:00" },
  "seven_day": { "utilization": 12.0, "resets_at": "2026-07-28T23:00:00.630585+00:00" },
  "extra_usage": { "is_enabled": false }
}
```

`utilization` is a percentage of the window consumed. `resets_at` is ISO-8601
with an offset. Both are exactly what admission control needs, and neither
requires predicting what a task will cost.

The response carries more than the two windows above. A `limits` array repeats
them as `session` and `weekly_all`, and adds `weekly_scoped`, a per-model limit
with its own percentage. Each entry has an `is_active` flag, and on the
observed responses the weekly limit is the active one. A governor reading only
`five_hour` and `seven_day` would sail into a limit it never looked at.

`resets_at` is stamped per request, to the microsecond, so two polls of one
unmoved window report times a fraction of a second apart. Comparing those
strings for equality never succeeds; comparing the instants with a tolerance
does.

The anchor itself holds still. Eight polls over three and a half minutes put
the five-hour reset inside a 1.5-second band around one instant, rather than
advancing with the clock. The window is scheduled, not a rolling five hours
from the last request, which is what makes a tolerance of seconds safe against
a genuine reset five hours away.

`scripts/spike-window.sh` reads this endpoint and prints one snapshot. It takes
the token from `CLAUDE_CODE_OAUTH_TOKEN` or from the credentials file, and
passes it to curl through a config file on stdin so it never reaches argv.

## What this changes

A3 said a rate-limit hit reports a machine-readable reset time, and the 429
refuted it: the reset arrives inside the prose of `result`, as a clock time
with no date. That still holds, and it no longer matters much. The reset is
machine-readable here, before a job is dispatched, rather than after one has
been rejected.

A second limit surfaces that nothing in the design accounted for. `seven_day`
is a separate window on a separate clock, and a governor watching only the
five-hour figure would sail into it.

`limit_dollars`, `used_dollars` and `remaining_dollars` all come back null on
this subscription, and utilization is the only currency the window reports.

That is not the same as dollars being irrelevant, which is what this document
concluded for a while. `total_cost_usd` turns out to be the best available proxy
for what a run takes from the window — see [what the window actually
counts](#what-the-window-actually-counts). The figures are null here; the
arithmetic behind them still predicts.

## Where it comes from, and what that costs

This is the endpoint Claude Code's own statusline tooling calls; ccstatusline
polls it and caches the answer in `~/.cache/ccstatusline/usage.json` for 180
seconds. It appears in no published API documentation, and the beta header
suggests it is versioned on Anthropic's terms rather than ours. Treat it as an
observed interface: check the shape at startup, and let the governor fall back
to dispatching blind rather than refusing to run when the call fails or the
schema moves.

Reading it is a single-user account holder reading their own usage with their
own credential, which sits inside the posture
[risks-and-spikes.md](../product-manager/archive/2026-08-04-risks-and-spikes.md) already records.

## Calibration this makes cheap

Polling utilization on either side of a job measures what that job took from
the window, in the window's own units. That measurement now exists for one job;
it is [below](#what-one-job-takes). A handful more across different token mixes
would answer what one cannot: whether output tokens, cache reads, or something
else drives the window, and how far the notional dollar figure diverges from it.

`spike-run` now polls either side of every run and records `window_before`,
`window_after` and `window_delta` in the ledger row. The delta is null when the
window reset between the polls, when either reading failed, and when either
snapshot has a shape the arithmetic cannot trust — a missing number is a gap in
the calibration, and a wrong one silently sets every governor threshold.

### What makes a delta mean anything

Three conditions, none of which the harness can check for itself.

**Nothing else may be spending the window.** Every session on this
subscription draws from the same allowance, including an interactive Claude
Code session sitting open on the laptop. A run's delta is the sum of
everything in flight while it ran, and the reset time does not move, so the
guard passes the number through as valid. `spike-batch` launches its runs
concurrently by design, which makes it the wrong instrument for this
measurement: it answers A1, and its deltas are unattributable. Calibration runs
one job at a time, with no other session open.

**The quantum is one percentage point.** `utilization` is reported as a whole
percent. A run consuming one or two percent of the five-hour window is measured
with 50–100% relative error, and a delta of `0` cannot be told apart from a run
that took nothing. Single-run deltas are not calibration data. Either sum many
runs across one window and divide, or use tasks large enough that the quantum
stops dominating.

**The figure has to be fresh.** ccstatusline caches this endpoint for 180
seconds, which suggested the number might lag the work it reports; if
aggregation trailed the run, every delta would read low, plausibly and wrongly.
It does not. A thirty-minute tail after `cal-01` is described below, and the
figure was already final one second after the job exited.

## What polling it repeatedly showed

`scripts/spike-settle.sh` polls on a fixed interval and appends one snapshot
per poll. Two probes on 2026-08-04 turned two of the conditions above from
cautions into measurements, and found a third thing nobody had asked about.

**The endpoint rate-limits the reading.** Polled every ten seconds, three
requests succeeded and the next fifty returned HTTP 429 with
`{"type": "rate_limit_error"}`, recovering for a single request at roughly
four-minute intervals. Polled every thirty seconds, eleven consecutive requests
succeeded. This is a limiter separate from the token window — the account was
at 32% and working normally throughout.

That reframes ccstatusline's 180-second cache. It is not an efficiency choice;
it is the accommodation this endpoint requires. A governor that polls before
every dispatch has to cache, and a governor that retries a failed poll
immediately turns a refusal into a longer one.

`spike-settle` gives up after five consecutive failures for that reason, which
is a rule the ten-second probe predates: `cal-03-cadence.jsonl` holds 55 rows
because nothing stopped it, and the same arguments now stop it at eight. The
recorded series is the evidence for the rule rather than a run of it.

The 429 also has a trap in it. This is the same status code a spent token
window returns, on the same host, and it means something entirely different
here. Anything reading `api_error_status` has to know which call produced it.

**The token behind the reading can go stale.** A probe on 2026-07-26 returned
HTTP 401 on every poll for five minutes. The same script against the same
credentials file succeeded on 2026-08-04, so the credential rotated in between
rather than the interface moving. A governor holding a token read once at
startup will eventually be holding an expired one, and the symptom is
indistinguishable from the endpoint being gone.

**Other sessions move the window by more than a job does.** Over ten minutes
with no barbarosa work running — but three unrelated Claude Code sessions open
on the laptop — the five-hour figure went 26% → 30% → 32%. For comparison, the
largest single run in the ledger emitted 30,000 output tokens, which is worth
perhaps seven points. Background load is not a small correction to a
calibration delta; it is the same size as the signal.

**The figure moves in steps, not continuously.** It held at 30.0 for six polls
across two and a half minutes, then jumped two points at once, then held again.
The steps are the neighbours, not the endpoint: on a quiet account the same
probe holds one value for as long as it is asked, and a job's cost appears
within a second of the job exiting. A delta taken from two polls minutes apart
can still straddle a step that belongs to work outside the run, which is an
argument about who else is running rather than about how the figure is
published.

## What one job takes

The account was quiet on 2026-08-04 for the first time since this document was
started, and the calibration finally ran. `cal-01` asked for a caching front end
to this endpoint — a task of the same shape as the earlier `s1-02` — and ran
alone in a worker VM for 668 seconds across 24 turns. The five-hour figure went
from 46% to 51%.

Five points bought 35,560 output tokens, 1,022,361 cache reads, 50,197 cache
writes and 25 fresh input tokens, at a notional $1.11.

At that mix one point of the five-hour window is roughly 7,100 output tokens and
200,000 cache reads, and the whole window is about twenty such jobs. Every
governor threshold has been waiting on a number of this kind. It also corrects
one this document carried: the estimate that a 30,000-token run was "worth
perhaps seven points" was high by about 40%.

Read it as an order of magnitude rather than a coefficient. One point of quantum
error on a delta of five is 20% before anything else, and a single token mix
cannot say which token drives the window.

It does not reconcile with the one ceiling ever observed, and the gap is worth
recording. That window refused work after 442,077 output tokens and 5.2M cache
reads. At `cal-01`'s rate those output tokens are 62 points and those cache
reads are 25, and no non-negative weighting of the two reaches 100 from there
while also fitting `cal-01`. Either the window weights a deliberation-heavy mix
more than a cache-heavy one, or — the simpler reading, and the one I would bet
on — that window was already carrying usage the ledger never saw, from the
interactive sessions the same account was running all afternoon. Two jobs with
deliberately opposite mixes, on an account as quiet as this one, would separate
them.

**The seven-day window did not move at all.** Its delta was zero for a job that
took five points of the five-hour figure, which is what the quantum predicts: a
week holds enough five-hour windows that one job sits far below one percent of
it. Single-job calibration can only be done against the five-hour number.

### A second mix, and what it points at

`s4-01` ran a few hours later on the same quiet account, and happened to carry a
very different token mix. It was not designed as the two-mix experiment; it was
a job the S4 audit needed something to watch, and the second calibration point
fell out of it.

A third run, `s4-02`, followed on the same evening.

| run | output | cache reads | five-hour delta | output per point | cache reads per point |
|---|---|---|---|---|---|
| `cal-01` | 35,560 | 1,022,361 | 5 | 7,112 | 204,472 |
| `s4-01` | 25,293 | 376,507 | 4 | 6,323 | 94,127 |
| `s4-02` | 33,096 | 473,999 | 4 | 8,274 | 118,500 |

Output per point spans 6,323 to 8,274, a spread of 31%. Cache reads per point
span 94,127 to 204,472, a spread of 117%. Neither column is tight, but only one
of them is plausibly a constant: on deltas of four and five a single quantum is
worth 20–25% on its own, which covers the output column and comes nowhere near
covering the other.

On these three, the window looked like it tracked generation and treated cache
reads as close to free. Three points, all the same shape of work, and the
working figure was 7,000 output tokens per point.

That model lasted until it was tested on purpose.

## What the window actually counts

`cal-02` and `cal-03` were built to pull the token mix apart. `cal-02` read two
files and wrote a long reference page; `cal-03` read the entire repository and
wrote a one-line-per-file index. The generation-only model predicted `cal-03`
would be nearly free — 8,531 output tokens is a point and a fifth — however much
it read.

It cost five points.

| run | operator | turns | output | cache write | cache read | notional cost | points | $ per point | output per point |
|---|---|---|---|---|---|---|---|---|---|
| `cal-01` | idle | 24 | 35,560 | 50,197 | 1,022,361 | $1.110 | 5 | 0.222 | 7,112 |
| `s4-01` | busy | 10 | 25,293 | 41,949 | 376,507 | $0.651 | 4 | 0.163 | 6,323 |
| `s4-02` | busy | 11 | 33,096 | 47,703 | 473,999 | $0.819 | 4 | 0.205 | 8,274 |
| `cal-02` | idle | 8 | 14,894 | 30,835 | 200,609 | $0.406 | 2 | 0.203 | 7,447 |
| `cal-03` | idle | 55 | 8,531 | 211,485 | 652,461 | $1.118 | 5 | 0.224 | 1,706 |
| `cal-04` | busy | 16 | 34,610 | 51,923 | 773,093 | $0.947 | 6 | 0.158 | 5,768 |

Output per point spans 1,706 to 8,274 — a factor of 4.9. Notional cost per point
spans $0.158 to $0.224 — a factor of 1.4. The run built to break the output
model sits at the top of the cost column rather than outside it.

### The remaining spread is mostly the operator

`s4-01` looked like an outlier at $0.163 until `cal-04` landed at $0.158, and
the two have something in common that has nothing to do with the job: I was
working in an interactive session on the same subscription while they ran.

The `operator` column records that. The three runs taken while I stayed idle
sit at $0.203, $0.222 and $0.224. Two of the three taken while I was working sit
at $0.158 and $0.163. The mechanism is not subtle — my own session spends the
window too, those points land inside the run's interval, and the job gets
charged for them. Extra points against a fixed job cost push dollars-per-point
down, which is exactly the direction the busy runs move.

`s4-02` at $0.205 is the exception, and I was working through that one as well,
so this is a tendency rather than a law.

Two consequences. The honest estimate comes from the idle runs, which put a
point at a little over **$0.21** and agree with each other to within 10% across
a fivefold range of token mix. And a measured delta is not only a lower bound
because of the aggregation lag — it is also an upper bound on *the job's own*
share whenever anything else is running. Calibration needs a quiet operator, not
just a quiet account.

Aggregated across every row that carries a window reading, the ledger reports
$0.210 a point, which is the same answer arrived at by a different route.

**The window counts what the pricing counts.** `total_cost_usd` is exactly the
four token counts multiplied by list prices, so it is already a weighted sum
that charges generation most and cache reads least — and that weighting is
evidently close to the window's own. `cal-03` was expensive because 55 turns of
reading wrote 211,485 tokens into the cache at four times the price of reading
them back, which the output-token model could not see at all.

The working figure is **$0.20 of notional cost per point**, so a five-hour window
holds about **$20** of notional spend, and `--max-budget-usd` bounds window
consumption after all. That is the opposite of what this document said when the
dollar fields came back null, and it is a far more useful result: the ceiling a
run is already given is denominated in the thing the window charges.

Held loosely, and the caveats are real. Five points; every recorded delta is a
lower bound because of the aggregation lag below; the quantum is worth 20–50% on
deltas this size; `s4-01` sits low at $0.163 and nothing yet explains why. All
five ran sonnet on one plan.

## What the tail showed

Thirty minutes of polling at ninety-second intervals followed `cal-01`, with
nothing else running.

**The figure is stable once it has moved.** The first poll after the job exited
already read 51.0, and it held at exactly 51.0 for eighteen consecutive polls
across twenty-seven minutes.

I first wrote that up as "the figure does not lag", and a later run showed that
was the wrong conclusion from this evidence. `cal-01`'s cost happened to be
aggregated before its after-poll; stability afterwards says nothing about how
long it took to appear. See [the lag that hid a
job](#the-lag-that-hid-a-whole-job) below.

**The scheduled reset lands where it says it will.** `resets_at` had been
reporting `05:40:00` all evening; the poll at `05:39:10` was refused, and the
poll at `05:40:40` read 0.0. The anchor is worth trusting to the minute.

**A window that has reset reports a null `resets_at`.** Not a stale timestamp,
and not the next one: `utilization` comes back `0.0` and `resets_at` comes back
`null`, on both the `five_hour` object and the matching `session` entry in
`limits`. The schedule appears to exist only once the window has been touched.
Anything computing time-until-reset meets `null` precisely when the window is
empty, which is exactly when it is safe to dispatch — a governor that treats the
null as an error refuses to work at the best moment it will ever have.

**The poll limit counts requests, not rate.** Sixteen consecutive polls
succeeded at thirty-second spacing and eighteen at ninety-second spacing before
the same HTTP 429. Tripling the interval bought two more readings, so this is a
small bucket with a slow refill rather than a rate the caller can stay under by
slowing down. A governor cannot poll its way around it; it has to cache.

## The lag that hid a whole job

`cal-02` recorded a `window_delta` of zero. It read 3.0 before the run and 3.0
after it, and the run was a real one: 332 seconds, eight turns, 14,894 output
tokens.

The figure was 5.0 forty-eight seconds later, and held there for fifteen polls
across seven minutes with nothing else on the account. So the run cost two
points, the after-poll was taken before those two points existed, and the ledger
recorded a run that appeared to be free.

| | |
|---|---|
| before-poll | 15:24:30 → 3.0 |
| run ends, after-poll | 15:30:03 → 3.0 |
| first settle poll | 15:30:51 → 5.0 |
| next fifteen polls, seven minutes | 5.0 |

**A before/after delta is a lower bound, not a measurement.** Whether it catches
a job's cost depends on where the aggregation falls relative to the poll, which
is not something the caller controls. Every delta in the ledger has to be read
that way, including the three the sections above are built on. The method that
works is: poll, run, then poll until the figure stops moving.

That also revives a question I had marked as settled. The previous session saw
the figure move in steps and could not tell periodic aggregation from bursty
neighbours; I attributed the steps to neighbours on the strength of `cal-01`'s
tail. This run had no neighbours and stepped anyway, so aggregation is periodic
and the earlier attribution was wrong.

The corrected `cal-02` point is the useful part: two points for $0.406 of
notional cost, or $0.203 a point, which is the middle of the column above.

## The seven-day window, and how it gets measured

The seven-day limit is the one flagged `is_active` on this account, and it is
the one the design knows least about. A governor that passes every five-hour
check can still exhaust the week, and that failure locks the account out for
days rather than hours.

Nothing measures it per job. Across six runs it moved by one point in total, so
a single job carries no signal at all — the quantum is the whole measurement.

`scripts/spike-weekly.sh` takes the other approach. It appends a row pairing the
current windows with the ledger's cumulative notional spend, and the difference
between any two rows gives dollars spent against points consumed. Differences
rather than absolutes, because the alternative needs the window's start instant
and every run inside it, and a laptop that slept through half the week can
supply neither. Rows are cheap — one endpoint read — so the series can run for
weeks beside ordinary work.

What it produces is an upper bound on what a job costs the week. Every other
session on the subscription moves the window and appears in no ledger, so
unattributed usage inflates the dollars-per-point estimate. For a governor
deciding whether to dispatch, erring toward "jobs are expensive" is the safe
direction to be wrong in — which is the opposite of the five-hour measurement,
where the same confound pushes the estimate down.

### Open questions

- Does reading this endpoint itself count against the window? Seventeen polls
  across ten minutes left the figure at 45.0 throughout, so if it costs
  anything, it costs less than the quantum can see.
- What is the bucket's capacity and refill rate? Two probes bracket the capacity
  near sixteen to eighteen requests. The refill is slower than the four-minute
  recovery seen once: after twenty-odd polls in ten minutes, fifteen idle
  minutes were needed before a request succeeded, which suggests continued
  polling during a lockout extends it.
- How long is the aggregation interval? The one measurement puts it under fifty
  seconds after a run ended, and a settle probe of a few minutes has always been
  enough, but nothing has measured the period itself.
- How big is the seven-day window in dollars? The accumulation series above is
  the instrument; it needs days of rows rather than another experiment.
- Does an idle operator close the spread completely? Three idle runs agree to
  within 10%. Three more, taken deliberately rather than by luck, would say
  whether $0.21 is the number or just the top of a range.
