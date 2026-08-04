# The usage endpoint rate-limits its own reading, and calibration needs a quiet laptop

This session built the instrument the utilization calibration was waiting on and
then failed to run the calibration, for a reason worth more than the measurement
would have been. Polling the usage endpoint on a short interval gets you refused
by a limiter nobody knew was there, and the laptop's own background sessions move
the five-hour window by as much as a spike job does. Both are now measured rather
than assumed, and the calibration is parked until the account is quiet.

The previous session left three next steps. This one closed none of them and made
the first one possible.

## What Was Done

### Confirmed the instrument was never broken

The last session's probe recorded ten polls of nulls and the session ended
believing the endpoint might have moved. Running the same script against the same
credentials file returned a reading immediately: five-hour at 26%, seven-day at
48%. The credential had rotated between the two sessions, so the earlier 401 was a
stale token rather than a lost interface.

That failure mode outlives the incident. A governor that reads a token once at
startup will eventually hold an expired one, and the symptom — a 401 on every poll
— is indistinguishable from the endpoint being withdrawn.

### Added spike-settle

`scripts/spike-settle.sh` polls the window on a fixed interval and writes one
snapshot per poll. A pair of readings either side of a job answers what the job
took; a series answers whether that number can be trusted, which is the question
the previous session parked.

It derives nothing from the series. A turnover mid-probe and the size of a step
are both visible in the rows, and computing either on the way past would put a
second copy beside the readings it came from. This was not the first design — see
the review note below.

### Found a rate limit on the reading itself

Polled every ten seconds, three requests succeeded and the next fifty returned
HTTP 429 with `{"type": "rate_limit_error"}`, recovering for a single request at
roughly four-minute intervals. Polled every thirty seconds, eleven consecutive
requests succeeded. The account was at 32% and working normally throughout, so
this is a limiter separate from the token window it reports on.

Two consequences for the governor. ccstatusline's 180-second cache is not an
efficiency choice but the accommodation this endpoint requires, so a governor
polling before every dispatch has to cache. And the 429 is the same status code a
spent token window returns, on the same host, meaning something else entirely —
anything reading `api_error_status` has to know which call produced it.

### Measured the background load, and stopped

Over ten minutes with no barbarosa work running, the five-hour figure went 26% →
30% → 32%. Three unrelated Claude Code sessions were open on the laptop —
zoo.nix, minerva, and herdr.el — and they were the only thing spending it. The
largest single run in the ledger emitted 30,000 output tokens, worth perhaps seven
points. Background load is the same size as the signal, not a correction to it.

The figure also moved in steps rather than continuously, holding at 30.0 for two
and a half minutes before jumping two points at once. Whether that is periodic
aggregation or bursty neighbours cannot be separated while the neighbours are
running, and the dense probe that would have separated them is the one the
endpoint refused.

The operator chose to come back to the calibration later rather than quiesce the
other sessions, so it is parked rather than abandoned.

## What's Next

- **Run the calibration on a quiet account.** Close the other Claude Code sessions,
  then run one job with a settle tail in a single uninterrupted invocation. Every
  governor threshold is still a guess.
- **Test detached execution.** Whether a job survives the SSH connection dropping;
  the half of S4 that has never run, and the one remaining gap the MVP needs.
- **Then write the deferred artifacts**, the job state model and the MCP tool
  contract.

## Gaps

- **No calibration data exists.** No ledger row carries a `window_delta` yet. The
  polling that spike-run does either side of a run has never been exercised against
  a real job.
- **The step pattern is unexplained.** Periodic aggregation and bursty load predict
  the same series at the only interval the endpoint tolerates.
- **The poll limit's shape is unknown.** Three fast requests then a four-minute
  lockout looks like a small token bucket, but two probes at two intervals do not
  pin it down.
- **`cal-03-cadence.jsonl` cannot be reproduced by the script committed beside it.**
  It holds 55 rows because nothing stopped it; the same arguments now stop at
  eight. It is the evidence for the give-up rule rather than a run of it, and
  `usage-oracle.md` says so.

## Skills and meta

### Skills used

- `code-critic` — one foreground review of the probe and its suite — found a
  swallowed stderr that destroyed the diagnosis on every misconfiguration, a
  reset-detector that announced a turnover on a backwards clock jump, two vacuous
  assertions, and a doc claim contradicted by the file it cited.

### Steering

- **The operator asked for the last five handoffs; two exist.** Answering the
  question as asked meant saying so and reading the commits since the most recent
  one, rather than padding to five or silently answering a smaller question.
- **`code-critic` proposed fixing the reset detection; it was deleted instead.**
  The check derived a warning from data every row already carried, had an
  absolute-value bug, and its tolerance had no test. Thirty lines and a helper went
  away, along with three of the review's findings. Taking a review's diagnosis
  without taking its prescription was the cheaper move.
- **The classifier blocked reading `~/.claude/.credentials.json`.** The claim that
  the token had rotated stayed an observation about two script runs rather than a
  statement about an expiry field, which is what the evidence actually supported.

### Meta

- The instrument found the finding. Nobody set out to measure a rate limit on the
  usage endpoint; a probe interval chosen for resolution ran into it, and the
  refusal was more useful than the reading would have been.
- Measuring the confound beat assuming it. `usage-oracle.md` already said "nothing
  else may be spending the window" as a precondition. Five free minutes of polling
  turned that into a number, and the number is what made parking the calibration
  obviously right instead of arguably cautious.
- Two probes cost nothing but wall time and produced three committed findings,
  against a calibration run that would have cost a dollar and produced a number
  with error bars wider than itself. The cheap measurement that says whether the
  expensive one is worth taking should come first.
