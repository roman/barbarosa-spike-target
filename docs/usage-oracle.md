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
this subscription. The window is not denominated in dollars here, so
`total_cost_usd` and `--max-budget-usd` bound token spend and say nothing
direct about window consumption. Utilization is the only currency the window
reports.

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
[risks-and-spikes.md](risks-and-spikes.md) already records.

## Calibration this makes cheap

Polling utilization on either side of a job measures what that job took from
the window, in the window's own units. A handful of jobs across different token
mixes would answer the question the ledger cannot: whether output tokens, cache
reads, or something else drives the window, and how far the notional dollar
figure diverges from it.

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
seconds, which suggests the number may lag the work it reports. If aggregation
trails the run, every delta reads low, plausibly and wrongly. Poll, wait, poll
again with nothing running, and see whether the reading moves.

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
Whether that is periodic aggregation or simply bursty neighbours cannot be
separated while the neighbours are running, and the dense probe that would have
told them apart is the one the endpoint refused. It matters either way: a delta
taken from two polls minutes apart can straddle a step that belongs to work
outside the run.

### Open questions

- Does reading this endpoint itself count against the window? If it does, the
  before-poll is the first thing in the window it is trying to measure.
- What does it report for a window that has expired but not been used since:
  stale utilization against a past `resets_at`, or zero?
- Is the step pattern periodic aggregation or bursty load? Answering it needs a
  quiet account and a poll interval the endpoint tolerates, which puts the
  floor near thirty seconds and the resolution near a step.
- What is the actual shape of the poll limit? Three fast requests then a
  four-minute lockout looks like a small token bucket, but two probes at two
  intervals do not pin it down.
