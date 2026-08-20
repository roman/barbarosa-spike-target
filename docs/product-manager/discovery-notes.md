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

## DVRY5 — The black box is the ralph loop, and most of it is built

*2026-08-19*

The story of an unattended night described a server that hands tickets to
workers, notices what is already done, updates the project notes, and keeps
going until the backlog is empty. Every one of those is a role the ralph loop
in socrates already performs.

`spec ready -a ralph` computes the unblocked frontier — approved, dependencies
closed, assignee matched — so a ticket blocked behind unfinished work never
enters it, and one that stops for a decision escalates to `.msgs/` instead of
guessing. The PM role reconciles task states and archives completed specs by
reading the handoff each session leaves in the repository. The project's
status comes from that written record rather than from an inference over the
commits.

Two gaps remain, and both are smaller than the parts that already work. Ralph
runs one session at a time, against a story that wants several at once. Its
controls — `.msgs/`, `.ralph-stop`, the handoffs — are files in the working
tree of whichever machine runs it, and a disposable machine takes them with it
unless they are pushed first.

So the receiver does not have to invent delegation. It has to move a loop that
already works onto a machine that is not the laptop.

## DVRY6 — The per-project cost is the sandbox, not the loop

*2026-08-19*

A repository earns a safe autonomous loop by wiring socrates' flake into its
own. That builds a Lima VM with no filesystem mounts, keeps the host's home
directory invisible to the agent, and exchanges project state over git. The
containment is real and the wiring is the price of it.

That price is the thing being removed, which is worth stating because it is
easy to hear as a convenience. The target is that barbarosa owns the sandbox,
so any repository can be worked on with no flake change, no VM and no setup of
its own.

It also widens what the receiver is. Handing out jobs is the visible half.
Supplying the containment a project would otherwise build for itself is the
half that decides whether anyone uses the first version.

## DVRY7 — Splitting the spec from the work costs one parameter

*2026-08-19*

A job should be able to read its spec from one repository and write code to
another. Ralph assumes they are the same: its End-of-Session Gate puts the
code, the task update and the handoff into a single commit.

Priced as a feature the split looks like twice the work. Priced as an
interface it costs nothing, and the second reading is the right one. Four
behaviours assume one repository — one commit per cycle, one branch fetched
and its commits counted into the account, one push credential scoped per
repository, and a single push that lands or does not, where two can leave the
code delivered and the ticket still open. None of them fires while both
parameters hold the same value.

So the tool takes both from the first day and early jobs pass the same value
twice. The job model already committed to this when it wrote down that nothing
should assume one branch per repository per job; this is what honouring it
costs, which is one parameter.

## DVRY8 — The demo is dug out when the operator returns

*2026-08-19*

[DVRY2](#dvry2--the-presentation-after-a-run-is-load-bearing) recorded that the
presentation after a run carries weight. The mapping session first placed it
inside the unattended night, as a ticket the machine works like any other —
screenshots, a document to read, instructions for playing with the result.

It moved. The presentation is produced when the operator comes back, by an
agent that walks the changes and the handoffs and reports what happened to the
backlog and what to run to see it. That keeps it out of the run, where it would
spend allowance and could fail like any other ticket, and puts it somewhere the
operator can ask a second question.

DVRY2's claim is unchanged. This session moved the producer and the timing.
