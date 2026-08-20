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
| RSK1 | Repositories destroyed through push privileges going wrong | **No** | Settled by SPK6, and standing on a ruleset per target repository |
| RSK2 | Cloud spend runs away during an unattended run | Yes, once | A15 · SPK11 |
| RSK3 | The weekly allowance burned with nothing to show for it | Yes, once | A16 · SPK12 |
| RSK4 | The run never happens, because whatever dispatches the work stopped when the laptop did | Yes, but the run is gone | Settled by SPK13, and standing on the dispatcher living on a droplet rather than in a session |

RSK1 is settled. SPK6 answered both A8 and A9 on 2026-08-09, and the evidence
is in [spk6-push-credential.md](../spikes/spk6-push-credential.md).

It leaves behind two standing requirements rather than a closed question, and
both are things to build rather than assumptions to test.

The write constraints are enforced by a ruleset on the target repository, not by
anything the credential carries. A repository with no ruleset gives a
`contents: write` token the full range of destruction, so whatever onboards a
target repository has to configure one.

The worker's credential helper is bound to `https://github.com`. Unscoped, it
would answer any host that asked, so a session pushing to a mistyped remote
would hand over the token. Anything that changes how a worker is given a
credential has to keep that binding.

RSK1 is the only one that cannot be walked back, which is why it is settled
first and why the release that proves it comes before the release that proves
the work is any good.

RSK2 and RSK3 are the same shape — a budget exhausted — and differ in whose
budget. One is money and the other is allowance, and only the first can be
solved by paying more.

RSK4 is settled. SPK13 answered A17 on 2026-08-18, and the evidence is in
[spk13-do-worker-boot-proof.md](../spikes/spk13-do-worker-boot-proof.md).

A dispatch creates an orchestrator droplet, and that droplet creates the worker,
waits out the session, pushes the branch and the account row to GitHub, and
deletes both machines. Run `spk13-10` started 22 seconds after this laptop began
to suspend, and it finished, pushed and cleaned up while the lid stayed shut.
The risk it was written against — a result where nothing happened and nothing
broke, which reads as a pass against every guard and a failure against the
outcome — no longer has a way to occur.

It leaves a standing requirement rather than a closed question. A run's output
has to land somewhere neither machine owns, because both are destroyed before
anyone reads it. Today that is a branch and an account row on the target
repository, fetched afterwards with `spike-dispatch --collect`. Anything that
changes where a run's results go has to keep that property, or a finished run
becomes indistinguishable from one that never ran.

## The unknowns, ranked worst-first

Ranking is by what a wrong answer costs, not by likelihood. The first two
are the only entries whose failure cannot be walked back.

| ID | Assumption | Why it matters | If it's wrong | Spike |
|----|-----------|----------------|---------------|-------|
| A10 | A socrates spec carries enough for an unattended agent to steer — assess the options an engineer would assess, pick one, and execute | The spec does three jobs at once; steering is the one never exercised without a human present | Runs end early and often on "human decision needed", or worse, end on decisions made badly with nobody watching | SPK7 |
| A11 | The outcomes listed against a ticket are checkable from outside the session that produced the work | It is the only evidence after a run not authored by the party under review | The report is narrative, the diff comes back, and the review cost that motivated barbarosa returns with it | SPK8 |
| A12 | Unsupervised output is close enough to supervised output to be worth reviewing at all | The premise of the whole system. Supervised runs with socrates have been useful; the unsupervised half is untested | barbarosa is a supervised tool with extra steps | SPK8 |
| A13 | A pooled worker that keeps cached clones between jobs does not leak state into the next run | Workers stopped being disposable when they started being pooled. Clean trees are now clean by construction, not by cleaning | One run's leftovers change another run's result, and the failure is invisible until it is not | SPK9 |
| A14 | A run stopped at a cost or allowance ceiling can resume without losing the work already done | Two of the three catastrophic outcomes are budget exhaustion, and holding beats aborting only if the hold is cheap | Exhausting the budget means losing the run's work, so the ceiling has to be set pessimistically and most of the allowance goes unused | SPK10 |
| A15 | Cloud spend on worker VMs can be capped so that no run can spend without bound | `--max-budget-usd` bounds what a run draws from the subscription. It says nothing about what the machines underneath it cost, and nothing has ever measured that | The unattended failure mode is a bill rather than a stalled job, and it is discovered at the end of the month | SPK11 |
| A16 | The weekly allowance can be sized well enough to set a ceiling against it | The seven-day window is the limit this account actually hits. It is still unsized, because no single job moves it more than its own precision | A ceiling against the weekly window is guesswork, and passing every five-hour check can still exhaust the week — which locks the account for days | SPK12 |

## The spikes

| ID | Settles | Shape |
|----|---------|-------|
| SPK7 | A10 | Run one real ticket from an existing socrates spec unattended, and count how many times it stops for a human and what it decided when it did not |
| SPK8 | A11, A12 | One unattended run against trancada; check the ticket's stated outcomes from outside the session, then judge the output against what a supervised run produced for comparable work |
| SPK9 | A13 | Two runs back to back on one pooled worker, second run assuming a clean tree |
| SPK10 | A14 | Stop a run at a synthetic ceiling mid-ticket and resume it |
| SPK11 | A15 · RSK2 | Run a worker for a measured hour, price it against the provider's own billing, then set a cap and confirm a run past it is stopped rather than billed |
| SPK12 | A16 · RSK3 | Keep appending `spike-weekly` rows across days and difference them; the answer needs elapsed time rather than another experiment |

SPK6 comes first and is not negotiable — it is the only one whose failure
costs something that cannot be rebuilt. SPK7 and SPK8 are the ones that
decide whether the product is worth building; SPK9 and SPK10 can wait for a
real failure to justify them.

SPK12 is already running. It needs days to pass rather than work to be done,
so it costs nothing to leave open and cannot be hurried by starting it again.

SPK13 has reported back, and the ordering it argued for held. It had to come
after the account of a run, because the account is what proved the dispatcher
outlived the lid. Every spike that measures a run can now assume the run
happened, which is the thing none of them could assume before.

## A boundary, not a spike: agent blast radius

The containment analysis lives in the archived register, under *The
containment weakened · 2026-08-07*. It is not repeated here because it has
not changed: constrain the operation rather than the repository, reads
anywhere the operator can read, writes that cannot force-push, cannot delete,
and land only under a namespace the job owns.

What that section marked as unproven was A8 and A9, and SPK6 has since answered
both. The analysis was explicit that the push credential does not inherit A6's
audited property by resembling it — it inherits it by being delivered and
audited the same way, which is what happened.

One line of it now reads differently, though. "Constrain the operation rather
than the repository" describes the intent correctly and the mechanism wrongly:
the operation is constrained *by* the repository, through a ruleset that has to
exist on each one.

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
