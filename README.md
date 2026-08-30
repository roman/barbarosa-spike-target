# barbarosa

A system that works your backlog while you sleep. You hand it a task and a
repository. It creates a throwaway machine, runs an unsupervised coding session
on it, and hands back a branch you review like a colleague's work.

The call that starts a job returns an identifier immediately and does not block.
The branch and the record of what the run spent arrive later.

The primary return is understanding rather than output; running real tickets is
the useful side effect. There is no delivery date to protect, so the effort goes
into removing uncertainty rather than into shipping features.

Read this first, then [release-1.md](docs/product-manager/release-1.md) for what is
being built now.

## Why it is hard

Every worker draws on one subscription's allowance, which refills on a clock.
Adding machines adds no capacity.

Exhausting that allowance stops everything, including your own interactive
Claude, until the clock comes round. A system that occasionally locks you out of
your own laptop is not an improvement on doing the work yourself.

So every job asks one question before it starts: **is there enough left?** For
most of this project's life nobody knew that question could be answered. The
allowance is not money, it is not itemised, and the vendor reports it coarsely.

## What is proven

Each line names the document that carries the evidence.

- **The allowance can be read before dispatching**, together with the time it
  next refills. This was not known to exist, and it is what makes admission
  control possible at all. [allowance.md](docs/developer/allowance.md)
- **A job's cost is predictable**, and in a figure the CLI already reports. The
  first theory was that output volume drives cost; a job built to disprove it
  did. What the window charges for is total priced work, and `--max-budget-usd`
  bounds it. [job-model.md](docs/developer/job-model.md)
- **A five-hour window holds roughly twenty to fifty ordinary jobs.** Enough for
  a night of unattended work, not enough to be careless.
  [the archived register](docs/product-manager/archive/2026-08-04-risks-and-spikes.md)
- **Running several jobs at once costs no penalty** at the numbers this project
  will use. The allowance is the ceiling; the machine count is nearly
  irrelevant.
- **A run survives losing its connection.** The session is detached under
  `setsid`, and a wrapper killed outright can rejoin the run it lost.
  [worker.md](docs/developer/worker.md)
- **A worker cannot destroy a repository.** Its credential cannot force-push and
  cannot delete, and the branches it creates are confined to a namespace the job
  owns. [push-credential.md](docs/developer/push-credential.md)
- **A run outlives the laptop.** A job dispatched from a laptop started after
  that laptop suspended, finished, pushed its results and deleted both machines
  it used. [spk13-unattended-run.md](docs/spikes/spk13-unattended-run.md)

## What is not proven

The live list is [risks-and-spikes.md](docs/product-manager/risks-and-spikes.md).
Three items matter most.

**The weekly allowance is unsized.** There are two limits, one over five hours
and one over seven days, and the seven-day one is what this account actually
hits. A system that checks only the short window can pass every check and still
exhaust the week, which locks the account for days. Sizing it is awkward because
a single job moves the weekly figure by less than the figure's own precision, so
the approach is patient rather than clever: record what is spent and what the
figure reads, over and over, and let the relationship emerge.

**The cloud ceiling needs a live proof.** The dispatcher now gives every run an
absolute deadline. Local and remote watchdogs cover the handoff and delete both
machines. A new image and a live deadline run must prove that mechanism against
DigitalOcean before the risk can close.

**Nobody knows whether a spec carries enough for an agent to steer alone.** The
spec does three jobs — it defines the problem, it steers the unattended run, and
it supplies the evidence the work is done. Only the middle one has never been
exercised without a person present.

## What runs today

A dispatch creates a machine that outlives the laptop. That machine creates a
worker, runs the session on it, pushes the branch and a record of the run to
GitHub, and deletes both machines. The result is fetched afterwards from the
repository it was pushed to, because neither machine still exists.

What is missing between that and the description at the top of this page is the
receiver: something always-on that accepts a request, decides whether there is
allowance to spend, and keeps a backlog moving without a person watching.

## Where to read next

| Document                                                        | Why you would open it                                 |
|-----------------------------------------------------------------|-------------------------------------------------------|
| [release-1.md](docs/product-manager/release-1.md)               | What is in the current release and what was cut       |
| [risks-and-spikes.md](docs/product-manager/risks-and-spikes.md) | Whether something is proven before you build on it    |
| [known-gaps.md](docs/developer/known-gaps.md)                   | What is weak in the machinery that exists             |
| [README.md](docs/README.md)                                     | How the documents are filed, and where a new one goes |
