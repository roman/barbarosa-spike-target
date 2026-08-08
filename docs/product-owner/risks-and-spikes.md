# barbarosa — Assumptions, Risks & Spike Plan

**Status:** open register · opened 2026-08-08

This is the live register. Assumptions leave it for
[archive/](archive/) once the spike that settles them reports back, so what
remains here is always what is still unknown. The first seven assumptions
and the five spikes that closed them are in
[archive/2026-08-04-risks-and-spikes.md](archive/2026-08-04-risks-and-spikes.md).

Numbering continues from that register rather than restarting, so a reference
to A6 in a handoff or a spike file still points at one assumption.

## The unknowns, ranked worst-first

Ranking is by what a wrong answer costs, not by likelihood. The first two
are the only entries whose failure cannot be walked back.

| ID | Assumption | Why it matters | If it's wrong | Spike |
|----|-----------|----------------|---------------|-------|
| A8 | A push credential delivered over stdin into a per-run `ssh-agent` stays off argv and disk, and dies with the run | It is the only failure on the list that is unrecoverable — a repository destroyed does not come back | A credential with write rights rests on a pooled worker that outlives the job that needed it | S6 |
| A9 | Write constraints — no force-push, no delete, branches only under a job-owned namespace — are enforceable at the forge rather than by convention | The containment answer rests on the constraint being real, not on the session choosing to respect it | Containment is a promise a misbehaving session can break, and the blast radius is every repository the credential reaches | S6 |
| A10 | A socrates spec carries enough for an unattended agent to steer — assess the options an engineer would assess, pick one, and execute | The spec does three jobs at once; steering is the one never exercised without a human present | Nights end early and often on "human decision needed", or worse, end on decisions made badly with nobody watching | S7 |
| A11 | The outcomes listed against a ticket are checkable from outside the session that produced the work | It is the only morning evidence not authored by the party under review | The morning report is narrative, the diff comes back, and the review cost that motivated barbarosa returns with it | S8 |
| A12 | Unsupervised output is close enough to supervised output to be worth reviewing at all | The premise of the whole system. Supervised runs with socrates have been useful; the unsupervised half is untested | barbarosa is a supervised tool with extra steps | S8 |
| A13 | A pooled worker that keeps cached clones between jobs does not leak state into the next run | Workers stopped being disposable when they started being pooled. Clean trees are now clean by construction, not by cleaning | One run's leftovers change another run's result, and the failure is invisible until it is not | S9 |
| A14 | A run stopped at a cost or allowance ceiling can resume without losing the work already done | Two of the three catastrophic outcomes are budget exhaustion, and holding beats aborting only if the hold is cheap | Exhausting the budget means losing the night's work, so the ceiling has to be set pessimistically and most of the allowance goes unused | S10 |

## The spikes

| ID | Settles | Shape |
|----|---------|-------|
| S6 | A8, A9 | Deliver a push credential the way S4 delivered the subscription token, audit it the same way, then try to force-push and delete from inside the worker and confirm both are refused |
| S7 | A10 | Run one real ticket from an existing socrates spec unattended, and count how many times it stops for a human and what it decided when it did not |
| S8 | A11, A12 | One overnight run against trancada; check the ticket's stated outcomes from outside the session, then judge the output against what a supervised run produced for comparable work |
| S9 | A13 | Two runs back to back on one pooled worker, second run assuming a clean tree |
| S10 | A14 | Stop a run at a synthetic ceiling mid-ticket and resume it |

S6 comes first and is not negotiable — it is the only one whose failure
costs something that cannot be rebuilt. S7 and S8 are the ones that decide
whether the product is worth building; S9 and S10 can wait for a real
failure to justify them.

## A boundary, not a spike: agent blast radius

The containment analysis lives in the archived register, under *The
containment weakened · 2026-08-07*. It is not repeated here because it has
not changed: constrain the operation rather than the repository, reads
anywhere the operator can read, writes that cannot force-push, cannot delete,
and land only under a namespace the job owns.

What that section marks as unproven is now A8 and A9 in the table above. The
analysis was explicit that the push credential does not inherit A6's audited
property by resembling it — it inherits it by being delivered and audited the
same way. S6 is where that gets audited.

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
