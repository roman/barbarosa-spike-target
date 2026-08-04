# The window costs 7,000 output tokens a point, and S4 is closed

The account went quiet for the first time, so the utilization calibration that
two sessions had parked finally ran. One job took five points of the five-hour
window, and two more jobs run for an unrelated purpose turned into a second and
third calibration point, which is what makes the number a rate rather than an
anecdote. S4 closed the same evening: the credential was audited on a live
worker instead of argued from the code, and the run now survives the connection
that starts it.

Four of the five exit criteria are now answered. Only S3 is untouched, and the
MVP defers it.

## What Was Done

### Measured what a job takes from the window

`cal-01` ran alone on a quiet laptop and moved the five-hour figure from 46% to
51%: five points for 35,560 output tokens, 1,022,361 cache reads and 668
seconds, at a notional $1.11.

The two jobs S4 needed as vehicles supplied the rest. `s4-01` and `s4-02` came
in at four points each, with cache-read volumes 2.7 and 2.2 times lower than
`cal-01` for comparable output. Output per point across the three lands at
6,323, 7,112 and 8,274 — a 31% spread against a quantum worth 20–25% on deltas
this size. Cache reads per point span 94,127 to 204,472, which is not a rate at
all.

So the window tracks generation and cache reads are close to free in it. The
working figure is 7,000 output tokens per point, plus or minus a quarter, for
the shape of task all three runs share — a specified coding task against this
repository. `usage-oracle.md` carries the table and the caveats.

That also dissolves the discrepancy the first measurement raised. A window
holding roughly 700,000 output tokens against the 442,077 the ledger recorded
before the one observed ceiling leaves a third unaccounted for, and the
background-load measurement from the previous session already named it: other
sessions on the same account.

### Learned three more things about the endpoint

A thirty-minute tail after `cal-01`, polling every ninety seconds with nothing
else running, showed the figure is **not lagged** — the first poll after the job
exited already read 51.0, and it held there for eighteen consecutive polls. A
before/after delta catches the whole job, which is what makes the calibration
above meaningful at all.

The five-hour window reset during that tail, on schedule, and reported
`utilization: 0.0` with a **null `resets_at`** rather than a stale or a future
one. A governor computing time-until-reset therefore meets null exactly when the
window is empty, which is the best moment it will ever have to dispatch. Reading
that null as an error would refuse work at precisely the wrong time.

The poll limiter **counts requests rather than rate**. Sixteen consecutive polls
succeeded at thirty-second spacing and eighteen at ninety-second spacing before
the same HTTP 429. Tripling the interval bought two readings, so a governor
cannot slow its way under this limit; it has to cache.

### Audited the credential on a live worker

`scripts/spike-audit.sh` reports where a token can be found on the machine it
runs on. Run against a guest mid-job, the token appeared in no process's
arguments and in no file under `/home`, `/root`, `/tmp`, `/var/tmp` or `/etc`.
It appeared in two process environments, `spike-run` and the claude wrapper,
which is the channel it is delivered through. The guest wrote no credentials
file, so nothing about the token outlived the run on disk.

A6 had held by construction since the VM was built. It now holds by observation.

The audit takes the token on stdin and keeps it in the shell's own memory: every
comparison is a bash pattern match and the one external search takes its pattern
through a process substitution. An audit that wrote the secret into the guest's
argv or filesystem would have manufactured the finding it exists to rule out.

### Detached the run from its connection

The job used to be one synchronous `ssh` command, so a dropped connection took
the run with it. It is now written to the guest as a runner script and launched
under `setsid` with its streams redirected, and its exit code comes back through
a file rather than through the connection.

I tested it by killing the wrapper with `SIGKILL` mid-run. The guest's
`spike-run` and claude processes kept going in their own session, and a fresh
`spike-sandbox --attach` rejoined the orphaned run, waited for it, saw exit code
0, and collected both the capture and the branch. `--attach` exists because
without it a surviving job cannot be recovered, which would make the property
true and useless.

Waiting is still the default, so the wrapper's contract is unchanged.

### Fixed two defects in the audit

Smoke-testing `spike-audit` against a planted canary before pointing it at a
worker caught both. `/proc/PID/environ` can pass a readability test and still
refuse to open, because of the ptrace access check rather than the file mode,
and the `2>/dev/null` was attached to `tr` rather than to the redirect — so the
failure reached stderr on every invocation.

The second only appeared once the suite existed. The roots were fixed at
`/home /root /tmp /var/tmp /etc`, which costs about seventy seconds per
invocation on this laptop against under a second on a fresh worker, and the
suite that calls it eight times took over ten minutes. Roots are now positional
arguments defaulting to the same list, the suite scopes itself to a directory it
creates, and it finishes in 2.3 seconds. A root that does not exist is now
refused rather than skipped, since `grep` passes over a missing directory
without complaint and an audit that searches nothing reports a clean bill of
health.

### Merged three worker branches and cleaned up

`spike-window-cache.sh` and suites for it and for `spike-audit` came back from
the three worker runs; all merged, shellcheck clean, 21 and 15 assertions
passing. I listed the VMs, confirmed all three branches were merged, then
deleted the three `barbarosa-worker-*` instances and confirmed nothing else had
existed to lose.

## What's Next

- **Run one job at an extreme token mix** — high output against almost no cache,
  or the reverse — to test the generation-only model. All three points so far
  share one task shape.
- **Retest A1 at four workers.** The four-worker batch that suggested a ceiling
  was cut short by an exhausted window, not by a concurrency cap.
- **S3, if resume or fork stops being deferred.** A4 and A5 are the only
  untested assumptions left.
- **Write the deferred artifacts**: the job state model and the MCP tool
  contract.

## Gaps

- **The rate covers one shape of work.** Three points, one evening, all
  specified coding tasks against this repository.
- **The poll bucket's refill is unmeasured.** Two probes bracket its capacity
  near sixteen to eighteen requests; nothing measures how fast it refills beyond
  one observation of a single request recovering every four minutes or so.
- **`seven_day` deltas are unusable per job.** Two of the three runs moved it by
  zero. Single-job calibration only works against the five-hour figure.
- **The sleep inhibitor was released at the end of the session**, so normal
  policy applies again: GNOME suspends after an hour idle, and closing the lid
  suspends on battery. Taking one for a future unattended run is
  `systemd-inhibit --mode=block --what=idle:sleep:handle-lid-switch --why=... sleep N`.
  Kill the `systemd-inhibit` process itself to release it early — killing the
  shell that launched it leaves the lock held, which is what happened here.

## Skills and meta

### Skills used

- `writing:author` — drafting the `usage-oracle.md` measurement sections — kept
  the register consistent with the existing document.
- `writing:handoff` — this note.

### Steering

- **The operator chose the cheap calibration over the two-mix experiment.**
  Offered one known job, two contrasting jobs, or parking it, they took the
  single job. The contrasting mixes then arrived free from the two jobs S4
  needed as vehicles, which is a better outcome than the expensive option would
  have bought: the same data, paid for by work that had another purpose.
- **The operator waived a review of merged worker output.** Offered a review
  pane on the 214 lines `cal-01` produced, they said commit it. I ran shellcheck
  and the suite before merging rather than treating the waiver as a reason to
  skip verification.

### Meta

- **I reported the repository state from a stale `git log` and got it wrong.**
  The first answer of the session said two handoffs existed and HEAD was
  `27595aa`; HEAD was three commits further along and a third handoff was
  sitting in the directory. The re-check that caught it was prompted by noticing
  the session's own environment snapshot disagreed with my command output.
  Cross-check a surprising read against a second source before building an
  assessment on it.
- **Smoke-testing an instrument against a planted canary found two defects the
  instrument would otherwise have hidden.** An audit that reports "nothing
  found" looks identical whether it is working or broken, so proving it can
  detect before trusting it to deny is not optional.
- **The preflight check paid for itself.** The uncommitted ledger row that
  blocked a run was a real staleness bug, not friction: the guest only sees
  pushed commits, and the run would have used the previous tree.
- **The cheap measurement kept coming first and kept being right.** A free
  ten-minute baseline probe established the account was quiet before any
  allowance was spent, and it was the thing that made the calibration
  interpretable rather than another unattributable delta.
