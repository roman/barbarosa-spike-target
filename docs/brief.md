# barbarosa: what it is for, and what the measurements changed

**Audience:** non-technical · **Status:** current as of 2026-08-04

## The goal

A system that works your backlog overnight. You hand it a task and a code
repository, it wakes up a throwaway machine, puts an AI coding session on it
unsupervised, and some time later hands back a finished branch you can review
like any colleague's work. You are asleep for the middle part.

This is a personal project, and the primary return is understanding rather than
output. The useful side effect is that it runs real tickets. That framing matters
for reading the rest of this: there is no delivery date to protect, so the effort
has gone into removing uncertainty rather than into shipping features. Where the
work found something inconvenient, it kept the finding instead of routing around
it.

## Why this is hard

Every worker draws from a single shared allowance attached to one subscription.
It refills on a clock. Adding machines does not add capacity.

The failure that creates is worse than it first sounds. Run too much at once and
the allowance empties, and then everything stops — not only the surplus work, but
the owner's own interactive tools, until the clock comes round. A system that
occasionally locks you out of your laptop by morning is not an improvement on
doing the work yourself.

So the whole design rests on one question, asked before every job: **is there
enough left?** For most of this project's life we did not know that question
could be answered at all. The allowance is not money, and it is not itemised. It
is an opaque figure the vendor keeps.

## What we found

**There is a way to ask.** The single most important discovery is that remaining
allowance can be read before dispatching a job, together with the exact time it
next refills. That was not known to exist, and it unblocks the entire design.
Everything below is refinement.

**Job cost is predictable, and in a currency we already had.** Our first theory
was that cost is driven by how much the AI writes. We built a job specifically to
disprove it, and it did: a job that wrote almost nothing but read a great deal
was expensive anyway. What the allowance charges for is the total priced work,
including the cost of re-reading context on every step.

The practical consequence is better than the theory. Every job already carries a
spending cap, and that cap turns out to limit allowance consumption too. The
control we needed was in our hands before we understood what it controlled.

**Roughly, a five-hour allowance holds a few dozen ordinary jobs.** Enough for an
overnight queue. Not enough to be careless.

**Running several jobs at once is not penalised**, at the small numbers this
system will ever use. We expected concurrency to be the constraint. It is not —
the allowance is the ceiling, and the number of machines is nearly irrelevant.

**Jobs now survive losing their connection.** Previously, closing the laptop
killed the work in progress. That is fixed, and the system can rejoin a job it
lost track of, which is what makes unattended overnight work possible at all.

**Our instruments were the least reliable part of the whole exercise.** Two
examples, because the pattern matters more than either one. The allowance figure
updates in bursts rather than continuously, so a naive before-and-after reading
reported an expensive job as free — we caught it only because a result looked too
good to be true. And a measurement taken while the owner is also working charges
the owner's usage to the job, which quietly biased a third of our readings until
we noticed all the odd ones shared that circumstance.

Neither defect was in the AI's work. Both were in how we were watching it. That
has been the consistent shape of this project.

## The weekly limit is the real risk

There are two allowances, not one: a short window measured in hours, and a longer
one measured in a week. The weekly limit is the one this account actually runs
into, and it is the one we understand least.

The danger is specific. A system that checks only the short window can pass every
check it makes and still exhaust the week. That failure locks the account for
days rather than hours, and it would arrive without warning, because nothing in
the short-window reading hints at it.

Measuring it is awkward because it barely moves. A single job shifts the weekly
figure by less than the figure's own precision, so no experiment on one job can
see it. The approach we have chosen is patient rather than clever: record what we
spend and what the weekly figure reads, over and over, and let the relationship
emerge from the accumulation. It costs nothing beyond the work we were doing
anyway, and the instrument for it is now built and taking readings.

It will take days rather than hours to produce an answer, and the answer will be
a cautious one — it will overstate what our own jobs cost the week, because other
work on the same account is counted in. For deciding whether it is safe to start
a job, overstating the cost is the right way to be wrong.

Until that number exists, any promise about how much work this system can absorb
in a week is a guess.

## How this becomes a working system

The design follows from the findings rather than from a plan written in advance:

- **Ask before dispatching.** Check the remaining allowance. If it is low, hold
  the job in a queue rather than starting it, and use the published refill time
  to decide when to try again.
- **Cap every job**, now understood as capping allowance rather than merely
  spend.
- **Remember the last reading** instead of asking constantly. The service that
  reports the allowance limits how often it will answer, and asking too often
  makes it stop answering for a while.
- **Degrade rather than refuse.** The reporting service is undocumented and may
  change without notice. If it stops answering, the system should keep working
  with reduced confidence, not stop.

The near-term build is a thin path end to end: submit a task, get an identifier
back immediately, check on it, receive a branch and a record of what it consumed.
The allowance-aware queueing comes straight after. It is deliberately second — a
skeleton that walks is worth more than a governor with nothing to govern.

## What is still open

**Being measured now.** How large the weekly allowance is, in the terms above.
This is the one open item that could change what the system promises.

**Already good enough to act on.** Our tightest readings are the three taken
while the owner happened to be idle, and they agree with each other to within
about a tenth across a wide range of job shapes. Those readings are as good as
the conditions they were taken in, and intending them would not have made them
better.

The weakness is not in the readings but in the record. We worked out afterwards
which runs were quiet, from recollection of what we were doing at the time, and
nothing in the data says so. That is worth fixing cheaply — have each run note
whether anything else was active — so the condition becomes evidence rather than
memory.

Beyond that we should stop, and it is worth saying why, because "take more
readings" has no natural end. The number exists to serve one decision: hold a job
back, or start it. That decision needs a safety margin far wider than our current
disagreement, since a system that dispatches when the allowance is nearly gone is
badly designed however good its cost estimate. Once the measurement error sits
comfortably inside the margin we would keep anyway, further readings stop
changing any decision. We are past that point. More would be for interest, not
for the system.

**Deferred on purpose.** Moving a session between machines is untested, and is
required only for pause-and-resume features that nothing currently depends on.
And the allowance is reported coarsely enough that small jobs cannot be measured
individually — confidence comes from accumulating many, not from any single one.
Both are known, neither is blocking, and both can wait.
