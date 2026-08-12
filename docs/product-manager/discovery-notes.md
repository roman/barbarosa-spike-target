# barbarosa — discovery notes

Findings that survived a session, each carrying the date it was made. The
maps and transcripts they came from are not kept: a written story map reads
as a vacation photo to anyone who was not in the session, and what is worth
keeping is whatever still means something six months later.

Identifiers are assigned once and never renumbered, so `DVRY3` points at the
same finding for the life of the project. New findings append rather than
reorder.

## DVRY1 — The socrates spec carries three jobs

*2026-08-08*

| When | What the spec does |
|------|--------------------|
| Before | Defines the *why* of the problem, and generates the ticket backlog from it |
| During | Gives the unattended agent enough to steer — assess the options an engineer would assess, pick one, execute |
| After | Supplies the evidence the work is done, through the outcomes listed against each ticket |

A thin spec does not fail in one place, deep into an unattended run. It fails
in all three at once: the tickets are wrong, the mid-run decisions are wrong,
and there is nothing left to check the result against.

The failure path confirms it. When a run goes badly the response is not to
adjust the agent or the prompt — it is to reiterate on the spec session and
run again. Every loop closes on the same document. That makes spec quality
the highest-leverage variable in the system, and it is currently unmeasured.

## DVRY2 — The presentation after a run is load-bearing

*2026-08-08*

Reviewing produced code is the largest part of what makes delegated work
expensive, and the intent is to review high-level architecture rather than
the diff. Those two positions only hold together if something after the run
stands in for reading the code.

The presentation of what changed is that something. Treating it as a
finishing touch to add once the pipeline works gets the dependency backwards:
without it the diff comes back, and the review cost that motivated the whole
project returns with it.

## DVRY3 — The evidence already exists, in two halves worth keeping apart

*2026-08-08*

Each ticket carries outcomes that should hold true, written from the spec
before the work starts. Each agent session in the ralph loop produces a
handoff explaining what it did.

The first is evidence, because it predates the work and was not written by
the party being checked. The second is narrative. A post-run view that puts
them side by side — outcome, claim, session — is cheaper to build than it
sounds, because both halves are generated already.

Conflating them is the trap. "Tested to work effectively" sounds like
evidence and is not, when the testing and the report both come from the
session under review.

## DVRY4 — Reviewing a codebase and reporting improvements: no-go

*2026-08-08*

This surfaced as a second use case — point an agent at a repository, get back
a report of refactorings and simplifications. It shares almost nothing with
the primary journey: no branch, no merge, no push, and so no blast radius,
which made it look like an attractive first release.

It was trashed on the grounds that auto-mode already handles it well enough.
Building for a problem that is already solved is waste. Recorded here so the
decision is not rediscovered as a fresh idea later.
