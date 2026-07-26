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

Worth doing before the governor gates anything, since every threshold it
enforces is a guess until then.
