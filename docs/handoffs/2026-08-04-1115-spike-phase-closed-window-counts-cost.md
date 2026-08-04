# The window counts cost, not generation — and the spike phase is closed

This session set out to run one more calibration and ended by overturning the
model the previous three points had supported. A job built specifically to break
the generation-only theory broke it. What replaces it is simpler and more useful:
the rate window charges close to what the vendor's price list charges, so the
spend ceiling every run already carries also bounds window consumption.

Two of my own earlier conclusions were wrong and are corrected in place. The
register is now closed, with four exit criteria answered and the fifth deferred
rather than open.

## What Was Done

### Refuted the generation-only model

`cal-02` and `cal-03` were written to pull the token mix apart. `cal-02` read two
files and wrote a long reference page; `cal-03` read the whole repository and
wrote a one-line-per-file index. The model predicted `cal-03` would be nearly
free — its 8,531 output tokens are barely a point.

It cost five.

Across six runs, output tokens per point span a factor of 4.9 while notional
dollars per point span 1.4. The window charges what the price list charges, which
is a weighted sum over all four token counts rather than generation alone.
`cal-03` was expensive because 55 turns of reading wrote 211,485 tokens into the
cache at four times the price of reading them back — a cost the output-token
model could not see.

A five-hour window holds about **$20** of notional spend. `--max-budget-usd`
therefore bounds the window, which reverses what `usage-oracle.md` said when the
endpoint's dollar fields came back null.

### Corrected the no-lag claim

`cal-02` recorded a `window_delta` of zero for a real 332-second run. The figure
moved from 3.0 to 5.0 forty-eight seconds after the after-poll was taken, then
held for seven minutes with nothing else running.

So the endpoint aggregates periodically, and a before/after delta catches a job's
cost only when a tick happens to fall inside the interval. Every delta recorded
before this session is a lower bound. The method that works is poll, run, then
poll until the figure stops moving.

That also reverses an attribution I made last night. The previous session saw the
figure move in steps and could not separate periodic aggregation from bursty
neighbours; I called it neighbours on the strength of `cal-01`'s tail. `cal-02`
stepped with no neighbours at all.

### Traced the remaining spread to the operator

`s4-01` had looked anomalous at $0.163 a point. `cal-04` landed at $0.158 beside
it, and the two share something that has nothing to do with the jobs: I was
working in an interactive session on the same subscription while both ran.

The three runs taken while I stayed idle sit at $0.203, $0.222 and $0.224, across
a fivefold range of token mix. My own session spends the window too, those points
land inside the run's interval, and the job is charged for them. `s4-02` at
$0.205 was also taken while I worked, so this is a tendency rather than a law.

A delta is therefore a lower bound on the window and an upper bound on the job's
own share. Calibration needs a quiet operator, not merely a quiet account. The
working figure is a little over **$0.21** a point.

### Built the seven-day accumulation

The weekly limit is the one flagged active on this account and nothing measures
it: six runs moved it by a single point between them, so the quantum is the whole
measurement.

`scripts/spike-weekly.sh` appends a row pairing both windows with the ledger's
cumulative notional spend. Any two rows differenced give dollars against points,
which needs neither the window's start instant nor an unbroken record of the runs
inside it — both unavailable on a laptop that sleeps. The first row is recorded.

Its estimate will be an upper bound, since other sessions move the window and
appear in no ledger. For a dispatch decision that is the safe direction.

### Wrote a non-technical brief

`docs/brief.md` explains the project and these findings for readers who will not
touch the code. It gives the weekly limit its own section as the one open item
that could change what the system promises.

A review comment on the draft asked what makes a deliberately-taken reading
better than an accidental one, and when the measuring stops. Both landed. A
reading is as good as the conditions it was taken in; the real weakness is that
which runs were quiet was reconstructed from recollection and appears nowhere in
the data. And the stopping rule is the decision the number serves: dispatch needs
a safety margin wider than our readings disagree, so once the error sits inside
that margin, more readings change nothing. That point is passed.

### Closed the register

Four exit criteria answered, one deferred. `docs/risks-and-spikes.md` carries the
table. The per-job ceiling the register asked for after the deliberation runaway
turned out to already exist in `--max-budget-usd`.

## What's Next

- **Write the job state model.** The measurements constrain it: a job can be
  running with nothing attached, and rejoining is a real transition rather than
  an error path.
- **Then the MCP tool contract**, which is mostly verbs over those states.
- **Then the walking skeleton.** `spike-sandbox` already launches detached and
  reattaches, and `spike-run` already produces the branch and the usage record,
  so the remaining work is a job store and an MCP surface over what exists.
- **Append a `spike-weekly` row at each session boundary.** One endpoint read,
  and it is what sizes the weekly window.
- **Reopen S3 before building resume or fork.** Session portability is untested,
  and nothing here supports assuming it works.

## Gaps

- **Operator activity is not recorded per run.** Which runs were quiet is
  reconstructed from memory. Having `spike-run` note whether anything else was
  active would turn that into evidence, and it is the one cheap fix left on the
  calibration.
- **`spike-weekly` has no test suite**, unlike every other script in `scripts/`.
- **The poll bucket's refill is slower than previously recorded.** After roughly
  twenty polls in ten minutes, fifteen idle minutes were needed before a request
  succeeded. Polling during a lockout appears to extend it.
- **A1 is still untested at four workers**, and the ledger row for `cal-02` still
  carries its uncorrected delta of zero; the corrected value lives only in
  `usage-oracle.md`.

## Skills and meta

### Skills used

- `writing:author` — the brief and the `usage-oracle.md` revisions — kept the
  register consistent across a document that now contradicts its own earlier
  sections by design.

### Steering

- **The operator asked for the extreme-mix calibration over writing the state
  model**, when offered the choice. It was the right call: the model that would
  have gone into the state document was wrong, and one job disproved it.
- **A review comment rejected a rhetorical move rather than a fact.** The brief
  had implied readings taken by chance were weaker than readings taken by design.
  They are not, and the comment forced a stopping rule where the draft had only
  an arbitrary "three more".
- **The operator deferred two open questions and asked for a work estimate on a
  third before approving it.** Presenting three options with effort and risk,
  and a recommendation against the expensive one, was what that needed.

### Meta

- **The measurement kept being wrong in ways the result did not advertise.** A
  delta of zero looked like a cheap job. A low dollars-per-point looked like an
  outlier job. Both were the instrument. The habit that caught them was
  disbelieving results that were convenient.
- **I repeated the previous session's mistake** of leaving a ledger row
  uncommitted, and the preflight caught it again. The check is doing work that
  memory is not.
- **Running a job for one purpose produced data for another, twice.** The two S4
  vehicle jobs became calibration points, and `cal-04` — written to add columns
  to a report — settled the outlier question. Dogfooding keeps paying in ways
  that are hard to plan for.
