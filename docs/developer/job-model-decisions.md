# What the job model decided, and why

**Status:** in progress · storming Timeline 1 · started 2026-08-06

This is the reasoning behind [the events board](../diagrams/timeline-1-events.puml).
The board holds the stickies; this holds the arguments that produced them. It
exists because the arguments kept ending up as notes on the diagram, and by the
fifth one the layout engine could no longer draw a timeline that read left to
right.

Read it as a record of choices, not as a specification. Several of these will be
wrong, and the reasoning is here so that whoever overturns them knows what they
are overturning.

## The three nouns

A **Job** is what the operator asked for. It holds the identity they keep — the
`job_id` the definition of done promises them — and it survives everything that
happens underneath.

A **Workspace** is the set of repositories a session is pointed at. The name
comes from herdr, where it means the same kind of thing.

A **Run** is one `claude -p` invocation. It holds the prompt it was actually
given.

The prompt sits on the Run rather than the Job because it can differ between
runs, and `spike-run` already works this way: it records a `task_digest` per
run, and a changed digest means the prompt changed even when the label did not.
A job that needs a second run because the first stopped early will not get the
same prompt twice.

The word "work" appeared early as a placeholder while "job" was contested. It
means nothing else and should not survive anywhere.

## One run per job, for now

A job will eventually need more than one run, for two reasons that have nothing
to do with each other.

**Continuation.** The work was interrupted — a ceiling, an exhausted window, a
crash — and the next run picks it up. Strictly sequential, and it needs the next
run to know what the last one did. That is S3, still untested and deliberately
deferred.

**Decomposition.** The work was split, and each run takes a different part.
These can go in parallel, and A1 says that is affordable: three concurrent
sessions cost 0.95 of what a fitted solo model predicts, so the window does not
punish concurrency at the widths this project will ever use.

What decomposition costs is isolation. Two runs in one workspace would write the
same repositories at once, so parallel runs need a worker and a workspace each,
one branch per repository per run, and something that decides what to do with
several branches afterwards.

So: build one run per job. Three commitments keep more than one possible without
building it now.

- The prompt lives on the Run, the identity on the Job.
- Results accumulate per Run rather than overwriting.
- Nothing assumes one branch per repository per Job.

The thing that decides how a job becomes runs is a policy, and it can stay
unnamed until there is more than one.

## Admission is per run, and the pool is checked first

The capacity check asks whether there is room to spend now, and only a run
spends. A job spends nothing. If a job needs a second run, that run has to pass
the gate again, because time has passed and the window may be gone. Admitting a
job once would authorise spending nobody checked.

So the event is `RunAdmitted`, and it is where a Run comes into existence. The
negative stays on the Job — `JobDeferred` — because nothing was created to
defer. That asymmetry is worth keeping rather than tidying: passing the gate
makes a new thing, failing it leaves the job exactly where it was, which is why
it returns to the gate instead of ending.

**"Dispatch" was the first name and it was wrong.** At that point in the
sequence no worker has been claimed and no run exists, so there is nothing to
dispatch and nowhere to dispatch it. The word came from queueing vocabulary and
smuggled in a step that had not happened.

**"Admitted" beats "accepted"** because acceptance already happened at
`JobSubmitted`, and a reader would ask what was accepted the second time.
Admission control is the standard term for passing a gate with a capacity, which
is exactly this. **"Deferred" beats "held"** because we know precisely when the
job can proceed — `resets_at` is accurate to the minute — and "held" describes
something stopped for an unknown reason.

**The pool is checked before the window**, which reverses the order the board
first had. A pool check is free and local. A window reading comes from an
endpoint that rate-limits its own reading: roughly twenty polls in ten minutes
cost fifteen idle minutes, and polling during the lockout extends it. Spending
that budget on a run we cannot place is waste.

**A full pool rejects rather than queues.** Queueing brings ordering,
starvation, and a promise about when the job will run that we cannot keep. The
cost is that rejection is synchronous, so the operator gets a refusal instead of
a `job_id`, and `vision.md`'s promise of an immediate id now has an exception.

**A deferred job releases its worker.** Claiming first means the window check
happens with a worker already taken, and waiting for `resets_at` with it idle
would starve the pool for a rejection we could have avoided.

## Workspaces are fresh, and nothing cleans up afterwards

One run per worker at a time. That single constraint removes most of the
cleaning problem.

The workspace is a fresh directory named for the run, so the working trees are
clean because nothing was there — not because anything cleaned them.
Repositories are cloned into it against a shared object store that is kept up to
date, which is what makes a pooled worker faster than a cold one.

Cleanup does not belong in the agent's own protocol. Three of the four endings
never reach it: a crash, a ceiling, an exhausted window. Cleanup that only runs
when nothing went wrong is cleanup you cannot rely on. Clean before work, in the
control plane, and treat anything afterwards as best effort.

The run directory is discarded once the result is collected, in that order. A
failed run has to stay readable — `spike-run` keeps whole run directories
precisely so a failure can be re-read rather than re-run out of the same window.

**A symlink to a shared repository folder does not work.** Writes would go into
the shared copy, so the always-clean copy stops being clean on the first write.
What is wanted is a clone with a shared object store — `git clone --reference`,
which git calls alternates. Private working tree, shared objects. One hazard: if
the shared store is pruned while a dependent clone points at its objects, the
dependent clone breaks.

## Two secrets, both dying with the run

The subscription token runs the session. One per account, shared by every
worker, which is why there is one window. A6 audited it: piped over stdin, never
in argv, never on disk, present in two process environments.

The push credential writes to the remotes. It exists only because the result
became a branch URL rather than something the host fetches. Compromise means
someone writes to your repositories rather than spending your window.

Both are injected per run and die with it. The push credential goes into a
per-run `ssh-agent` so it never reaches disk.

**SSH agent forwarding does not work here.** The run is launched under `setsid`
precisely so it outlives the connection, and A6 proved that by killing the
wrapper with SIGKILL and rejoining later. When the connection ends, the
forwarded socket dies with it, so a push at the end of a long unattended run
would find nothing. Forwarding also hands the session every key in the agent,
which reverses the deliberate choice in `worker-vm.md` to keep `~/.ssh` away
from it.

**The push credential inherits nothing from A6.** It is delivered the same way,
but it has never been audited. That is a spike, not an assumption.

## The worker pushes, whatever happened

The worker does the pushing, not the control plane. Two reasons, and both apply:
the session can push as it works, and the result does not depend on us ever
coming back.

**Everything committed gets pushed, including partial work.** Committing is the
agent's judgment; pushing is only transport. A guaranteed push does not publish
half-finished work — it propagates commits the session already chose to make. If
it committed nothing, the push is empty and `BranchUnchanged` fires. What this
buys is that a run stopped at its ceiling still leaves behind whatever it
managed, rather than spending real window for nothing.

**Discovered repositories are pushed too.** The declared set is a seeding hint
for the cache, not a permission boundary. Pre-declaring as a boundary was
considered and rejected: it makes the worker markedly less capable than the
laptop it stands in for, and the point of the system is that it feels like the
same environment running overnight.

**Writes are constrained by operation instead.** Read anywhere the operator can
read. No force-push, no deletion, and created branches confined to a namespace
the job owns. That leaves the one containment support still standing — nothing
merges without review — and stops a misbehaving session from destroying work
that already exists.

## Nobody judges whether the work was done

`RunFinished` records that the session ended normally. It says nothing about
whether the goal was met, and that is deliberate: a session can exit cleanly
having decided the task was impossible.

There is no verdict event. An agent's self-assessment is not worth recording,
and what the system can observe is factual — a branch moved, or it did not.
Whether that counts as done is a judgment the operator makes when they read it,
which is what `vision.md` already says the definition of done is.

## Naming rules that came out of the session

**Events are past-tense verbs.** `RepositoryAtBase` was proposed and rejected
for being a state.

**Names are written in CamelCase even in conversation**, because an awkward name
is the cheapest signal that the event is wrong. `AllowanceRead` did not survive
it — "read" could be a verb or a noun and the name did not say. `NoCommitsFound`
did not survive it either, because it named an absence.

**Mechanism does not belong in a name.** `RepositoryUpdatedFromCache` said how,
not what. The test: if the vendor exposed window points directly, would the fact
change? If only the instrument moves, the instrument is a detail.

**Finished, not completed.** English separates them — "finished" describes the
activity stopping, "completed" describes the task being whole — and only one of
those is a claim we can make.

**The four endings are named for what stopped the run.** `RunFinished` is the
one the agent chose. The other three are imposed: `CapacityCeilingReached` is
our limit on a single run's share, `SharedCapacityExhausted` is the account-wide
window gone, and `RunCrashed` is everything else.

`RunCrashed` stays coarse on purpose. It covers an API error, the CLI dying, and
output that would not parse, which are three causes with one consequence.
Vernon's granularity rule says to model a fine-grained event only when it
matters to the core domain, and `spike-run` already keeps the detail in
`is_error`, `subtype`, `api_error_status` and the raw output.

## Money is the instrument, not the resource

This confused the operator from the start and it is worth stating plainly.

Nothing is billed per use. The subscription is a flat fee, so money is not the
scarce thing. The scarce thing is the rate window: use too much and everything
stops, including the operator's own interactive Claude, until the clock comes
round.

The vendor reports that window only as a percentage used, coarsely and in
bursts, which cannot tell you what a job will cost before you run it. The CLI
separately reports `total_cost_usd` per run — what the same work would have cost
on the pay-per-token API. It is a price tag, not a bill.

The first theory was that window use tracks output tokens. `cal-03` was built to
break it and did: it wrote 8,531 output tokens, which the theory said should be
nearly free, and it cost five points. What does track the window is that
notional dollar figure. Across six runs, dollars per point varied 1.4 times
while output tokens per point varied 4.9.

So the dollars are a proxy, calibrated at about $0.21 per utilization point from
three readings taken while nothing else was running. Three caveats travel with
it: the relationship is undocumented and can change without notice; it is
calibrated on the five-hour window only, while the seven-day window is the one
this account actually hits; and readings taken while the operator was working
charged their usage to the job, so anything derived from them overstates cost,
which is the safe direction.

That is why the ceiling event is `CapacityCeilingReached` rather than anything
naming money. The dollars are how we measure. The window is what we spend.

## Still open

- Whether an ending of the run ends the job, or only the run.
- Two endings the board does not carry. `RunNeverStarted` and
  `WrapperStoppedWatching` are in use by
  [account-of-the-night.md](account-of-the-night.md), which needs them to
  distinguish a night that produced no run from one that produced nothing. The
  board models the job rather than the thing running it, so neither has a
  sticky yet.
- What a job did when two repositories committed and one did not.
- That the cached workspace carries state between jobs, which is the
  containment boundary `../product-manager/archive/2026-08-04-risks-and-spikes.md` used to rest on.
- That admission rests on a reading which is always behind.
- That the push credential has never been audited.

`SharedCapacityExhausted` deserves a mention here too. It should never fire,
because admission checks capacity first. When it does, it means the reading was
stale, or the operator was working, or another worker spent the window after our
reading. It is the only feedback the system gets about how wrong its admission
margin is, and nothing currently consumes it.
