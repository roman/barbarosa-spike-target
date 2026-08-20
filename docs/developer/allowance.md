# Reading remaining allowance

Admission control needs to know how much of the rate window is left before it
dispatches a job. An undocumented endpoint answers that.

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

`utilization` is the percentage of the window consumed. `resets_at` is when it
refills. Neither requires predicting what a task will cost.

`scripts/spike-window.sh` reads the endpoint and prints one snapshot. It takes
the token from `CLAUDE_CODE_OAUTH_TOKEN` or from the credentials file and passes
it to curl through a config file on stdin, so it never reaches argv.

This is the endpoint Claude Code's own statusline tooling calls. It appears in
no published documentation and the beta header suggests it is versioned on
Anthropic's terms. Treat it as an observed interface: check the shape at
startup, and fall back to dispatching blind rather than refusing to run when the
call fails or the schema moves.

## What a job costs the window

A point of the five-hour window costs about **$0.21** of the notional figure the
CLI reports as `total_cost_usd`, so the window holds roughly **$20** of notional
spend. `--max-budget-usd` therefore bounds window consumption, not merely token
spend — the ceiling a run already carries is denominated in what the window
charges.

Six calibration runs, with the operator column recording whether an interactive
session was open on the same subscription at the time:

| run | operator | turns | output | cache write | cache read | notional | points | $ per point |
|---|---|---|---|---|---|---|---|---|
| `cal-01` | idle | 24 | 35,560 | 50,197 | 1,022,361 | $1.110 | 5 | 0.222 |
| `cal-02` | idle | 8 | 14,894 | 30,835 | 200,609 | $0.406 | 2 | 0.203 |
| `cal-03` | idle | 55 | 8,531 | 211,485 | 652,461 | $1.118 | 5 | 0.224 |
| `cal-04` | busy | 16 | 34,610 | 51,923 | 773,093 | $0.947 | 6 | 0.158 |
| `s4-01` | busy | 10 | 25,293 | 41,949 | 376,507 | $0.651 | 4 | 0.163 |
| `s4-02` | busy | 11 | 33,096 | 47,703 | 473,999 | $0.819 | 4 | 0.205 |

Output tokens per point vary by a factor of 4.9 across those rows. Notional cost
per point varies by 1.4. `cal-03` was built to break the theory that generation
drives the window — it wrote 8,531 output tokens and cost five points anyway,
because 55 turns of reading wrote 211,485 tokens into the cache at four times
the price of reading them back.

The window counts what the pricing counts. `total_cost_usd` is the four token
counts at list prices, already weighted to charge generation most and cache
reads least, and that weighting is close to the window's own.

The three idle runs agree within 10% at a little over $0.21. The busy runs sit
low because the operator's own session spends the window inside the job's
interval, and the job gets charged for it. Aggregating every ledger row that
carries a window reading gives $0.210 a point by a different route.

Hold it loosely. Deltas this small carry 20–50% quantum error, every recorded
delta is a lower bound for the reason below, and all six runs were sonnet on one
plan.

## Seven traps for anything that reads this

**The reading is rate-limited, separately from the token window.** Polled every
ten seconds, three requests succeeded and the next fifty returned HTTP 429.
Polled every thirty seconds, eleven succeeded in a row. Two probes put the
bucket near sixteen to eighteen requests with a slow refill, and polling during
a lockout extends it. A governor cannot poll its way around this; it has to
cache. ccstatusline's 180-second cache is the accommodation this endpoint
requires rather than an efficiency choice.

**That 429 is the same status code a spent token window returns**, on the same
host, meaning something entirely different. Anything reading `api_error_status`
has to know which call produced it.

**The credential behind the reading rotates.** A probe returned HTTP 401 on
every poll for five minutes; the same script against the same file succeeded
nine days later. A governor holding a token read once at startup will eventually
hold an expired one, and the symptom is indistinguishable from the endpoint
being gone.

**Reading only `five_hour` and `seven_day` misses the active limit.** The
response carries a `limits` array that repeats both and adds `weekly_scoped`, a
per-model limit with its own percentage and an `is_active` flag. On this account
the weekly limit is the active one.

**An empty window reports `resets_at` as `null`**, not as a stale timestamp and
not as the next one. `utilization` comes back `0.0` alongside it. Anything
computing time-until-reset meets that null precisely when the window is empty,
which is exactly when it is safest to dispatch. Treating it as an error refuses
work at the best moment available.

**`resets_at` is stamped per request to the microsecond**, so two polls of one
unmoved window report times a fraction of a second apart. Compare instants with
a tolerance; comparing the strings never matches. The anchor itself holds still:
eight polls over three and a half minutes put the reset inside a 1.5-second band,
so the window is scheduled rather than rolling.

**A before/after delta is a lower bound, not a measurement.** Aggregation is
periodic. `cal-02` read 3.0 before and 3.0 after a real 332-second run, then 5.0
forty-eight seconds later, and the ledger recorded a job that appeared free.
Whether a delta catches a job's cost depends on where aggregation falls relative
to the poll, which the caller does not control. The method that works is poll,
run, then poll until the figure stops moving.

## Why a single run cannot calibrate anything

Two conditions the harness cannot check for itself.

**The quantum is one percentage point.** A run consuming one or two percent is
measured with 50–100% relative error, and a delta of `0` cannot be told from a
run that took nothing. Either sum many runs across one window and divide, or use
tasks large enough that the quantum stops dominating.

**Nothing else may be spending the window.** Over ten minutes with no barbarosa
work running but three unrelated sessions open, the five-hour figure went 26% →
30% → 32%. Background load is the same size as the signal, not a correction to
it. That makes `spike-batch` the wrong instrument here — it launches runs
concurrently by design, so its deltas are unattributable. Calibration runs one
job at a time with the operator idle.

`spike-run` polls either side of every run and records `window_before`,
`window_after` and `window_delta`. The delta is null when the window reset
between polls, when either reading failed, or when either snapshot has a shape
the arithmetic cannot trust.

## The seven-day window is unsized

The seven-day limit is the one flagged `is_active` on this account, and the one
the design knows least about. A governor that passes every five-hour check can
still exhaust the week, and that locks the account out for days rather than
hours.

Nothing measures it per job. Across six runs it moved one point in total, so a
single job carries no signal — the quantum is the whole measurement.

`scripts/spike-weekly.sh` takes the other approach. It appends a row pairing the
current windows with the ledger's cumulative notional spend, and the difference
between any two rows gives dollars spent against points consumed. Differences
rather than absolutes, because absolutes need the window's start instant and
every run inside it, and a laptop that slept through half the week can supply
neither. A row costs one endpoint read, so the series can run for weeks beside
ordinary work.

It produces an upper bound. Every other session on the subscription moves the
window and appears in no ledger, so unattributed usage inflates the estimate.
For a governor deciding whether to dispatch, erring toward "jobs are expensive"
is the safe direction — the opposite of the five-hour measurement, where the
same confound pushes the estimate down.

## Open questions

- **How big is the seven-day window in dollars?** The accumulation series above
  is the instrument, and it needs days of rows rather than another experiment.
- **How long is the aggregation interval?** One measurement puts it under fifty
  seconds after a run ends. Nothing has measured the period itself.
- **What is the poll bucket's capacity and refill rate?** Bracketed near sixteen
  to eighteen requests. After twenty-odd polls in ten minutes, fifteen idle
  minutes were needed before one succeeded.
- **Does an idle operator close the spread completely?** Three idle runs agree
  within 10%. Three more, taken deliberately rather than by luck, would say
  whether $0.21 is the number or the top of a range.
- **Does reading the endpoint cost anything?** Seventeen polls across ten
  minutes left the figure unchanged, so less than the quantum can see.
