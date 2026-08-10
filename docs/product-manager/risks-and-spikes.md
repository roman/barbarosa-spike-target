# barbarosa — Assumptions, Risks & Spike Plan

**Status:** open register · opened 2026-08-08

This is the live register. Assumptions leave it for
[archive/](archive/) once the spike that settles them reports back, so what
remains here is always what is still unknown. The first seven assumptions
and the five spikes that closed them are in
[archive/2026-08-04-risks-and-spikes.md](archive/2026-08-04-risks-and-spikes.md).

Numbering continues from that register rather than restarting, so a reference
to A6 in a handoff or a spike file still points at one assumption.

Three series run through this document. `A` numbers an assumption — something
believed and not yet proven. `RSK` numbers a risk — an outcome bad enough to
plan against, whether or not any assumption is wrong. `SPK` numbers a spike,
the work that settles one or the other. Spikes were written as bare `S` before
2026-08-08 and the numbers did not change, so `S6` and `SPK6` are the same
spike; documents dated earlier use the older form and are left as written.

## The risks

A risk is what goes wrong, stated without reference to any particular cause.
Assumptions are how a risk is currently held shut.

| ID | Risk | Recoverable | Held shut by |
|----|------|-------------|--------------|
| RSK1 | Repositories destroyed through push privileges going wrong | **No** | A8, A9 · SPK6 |
| RSK2 | Cloud spend runs away overnight | Yes, once | A15 · SPK11 |
| RSK3 | The weekly allowance burned with nothing to show for it | Yes, once | A16 · SPK12 |
| RSK4 | The night never runs, because whatever dispatches the work stopped when the laptop did | Yes, but the night is gone | A17 · SPK13 |

RSK1 is the only one that cannot be walked back, which is why it is settled
first and why the release that proves it comes before the release that proves
the work is any good.

RSK2 and RSK3 are the same shape — a budget exhausted — and differ in whose
budget. One is money and the other is allowance, and only the first can be
solved by paying more.

RSK4 costs nothing and fails the release anyway. Release one is written
around closing the lid, so a dispatcher that closes with it produces a
morning where nothing happened and nothing broke. That reads as a pass
against every guard and a failure against the outcome.

## The unknowns, ranked worst-first

Ranking is by what a wrong answer costs, not by likelihood. The first two
are the only entries whose failure cannot be walked back.

| ID | Assumption | Why it matters | If it's wrong | Spike |
|----|-----------|----------------|---------------|-------|
| A8 | A push credential delivered over stdin into a per-run `ssh-agent` stays off argv and disk, and dies with the run | It is the only failure on the list that is unrecoverable — a repository destroyed does not come back | A credential with write rights rests on a pooled worker that outlives the job that needed it | SPK6 |
| A9 | Write constraints — no force-push, no delete, branches only under a job-owned namespace — are enforceable at the forge rather than by convention | The containment answer rests on the constraint being real, not on the session choosing to respect it | Containment is a promise a misbehaving session can break, and the blast radius is every repository the credential reaches | SPK6 |
| A10 | A socrates spec carries enough for an unattended agent to steer — assess the options an engineer would assess, pick one, and execute | The spec does three jobs at once; steering is the one never exercised without a human present | Nights end early and often on "human decision needed", or worse, end on decisions made badly with nobody watching | SPK7 |
| A11 | The outcomes listed against a ticket are checkable from outside the session that produced the work | It is the only morning evidence not authored by the party under review | The morning report is narrative, the diff comes back, and the review cost that motivated barbarosa returns with it | SPK8 |
| A12 | Unsupervised output is close enough to supervised output to be worth reviewing at all | The premise of the whole system. Supervised runs with socrates have been useful; the unsupervised half is untested | barbarosa is a supervised tool with extra steps | SPK8 |
| A13 | A pooled worker that keeps cached clones between jobs does not leak state into the next run | Workers stopped being disposable when they started being pooled. Clean trees are now clean by construction, not by cleaning | One run's leftovers change another run's result, and the failure is invisible until it is not | SPK9 |
| A14 | A run stopped at a cost or allowance ceiling can resume without losing the work already done | Two of the three catastrophic outcomes are budget exhaustion, and holding beats aborting only if the hold is cheap | Exhausting the budget means losing the night's work, so the ceiling has to be set pessimistically and most of the allowance goes unused | SPK10 |
| A15 | Cloud spend on worker VMs can be capped so that a night cannot run away | `--max-budget-usd` bounds what a run draws from the subscription. It says nothing about what the machines underneath it cost, and nothing has ever measured that | The overnight failure mode is a bill rather than a stalled job, and it is discovered at the end of the month | SPK11 |
| A16 | The weekly allowance can be sized well enough to set a ceiling against it | The seven-day window is the limit this account actually hits. It is still unsized, because no single job moves it more than its own precision | A ceiling against the weekly window is guesswork, and passing every five-hour check can still exhaust the week — which locks the account for days | SPK12 |
| A17 | Whatever dispatches jobs can run somewhere that survives the laptop closing | Every document names a control plane and none of them says where it runs. The target outcome of release one begins with closing the lid | The dispatcher lives in the session or on the laptop, so the night ends when the operator goes to bed and the whole release proves nothing | SPK13 |

## The spikes

| ID | Settles | Shape |
|----|---------|-------|
| SPK6 | A8, A9 · RSK1 | Deliver a push credential the way SPK4 delivered the subscription token, audit it the same way, then try to force-push and delete from inside the worker and confirm both are refused |
| SPK7 | A10 | Run one real ticket from an existing socrates spec unattended, and count how many times it stops for a human and what it decided when it did not |
| SPK8 | A11, A12 | One overnight run against trancada; check the ticket's stated outcomes from outside the session, then judge the output against what a supervised run produced for comparable work |
| SPK9 | A13 | Two runs back to back on one pooled worker, second run assuming a clean tree |
| SPK10 | A14 | Stop a run at a synthetic ceiling mid-ticket and resume it |
| SPK11 | A15 · RSK2 | Run a worker for a measured hour, price it against the provider's own billing, then set a cap and confirm a run past it is stopped rather than billed |
| SPK12 | A16 · RSK3 | Keep appending `spike-weekly` rows across days and difference them; the answer needs elapsed time rather than another experiment |
| SPK13 | A17 · RSK4 | Put the dispatcher somewhere that is not the laptop, close the lid, and confirm a job it dispatched afterwards ran |

SPK6 comes first and is not negotiable — it is the only one whose failure
costs something that cannot be rebuilt. SPK7 and SPK8 are the ones that
decide whether the product is worth building; SPK9 and SPK10 can wait for a
real failure to justify them.

SPK12 is already running. It needs days to pass rather than work to be done,
so it costs nothing to leave open and cannot be hurried by starting it again.

SPK13 comes early for a different reason than SPK6 does. It is cheap and needs
no credential, and until it reports back every other spike is measuring a night
that might not have run. What it cannot come before is the account of the
night, because the account is what proves the dispatcher outlived the lid. That
puts it third in release one's build order rather than second.

## A boundary, not a spike: agent blast radius

The containment analysis lives in the archived register, under *The
containment weakened · 2026-08-07*. It is not repeated here because it has
not changed: constrain the operation rather than the repository, reads
anywhere the operator can read, writes that cannot force-push, cannot delete,
and land only under a namespace the job owns.

What that section marks as unproven is now A8 and A9 in the table above, and
the outcome they hold shut is RSK1. The analysis was explicit that the push
credential does not inherit A6's audited property by resembling it — it
inherits it by being delivered and audited the same way. SPK6 is where that
gets audited.

## A boundary, not a spike: Terms of Service

Carried forward from the archived register, unchanged, because it is a
standing rule rather than a settled question.

Whether unsupervised, machine-driven use of a personal Max subscription is
allowed is a policy question, so no spike settles it. The posture is
single-user, single-account, self-serving, and hobby-scale, which is what
`claude -p` and `claude setup-token` are built to support. The concern is
shape rather than volume: if barbarosa drifts toward always-on saturation,
multiple accounts, or output consumed by anyone but me, stop and re-read the
current Usage Policy and Consumer Terms before continuing.
