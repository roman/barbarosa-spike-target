# The job model stormed out, and release one cut back to an experiment

This session ran an EventStorming pass over barbarosa's primary journey, then
contrasted what came out of it against the release-one slice that a story-mapping
session had produced earlier the same day. The two disagreed, and the disagreement
was the useful part: the board had modelled a pool, deferral, multi-repository
workspaces and per-run credentials, none of which release one needs, while release
one carried a loop and several machines that its own stated outcome does not
require.

The finding that changes the most is that nothing anywhere says where the
dispatcher runs. Release one's target outcome opens with closing the laptop lid.
If the thing that dispatches jobs closes with it, the morning is indistinguishable
from a night that passed every guard, and the release proves nothing. That is now
RSK4.

The session ended on the operator's call to stop modelling and build. Storming
makes the solution right and it costs momentum; release one exists to find out
whether the machinery works at all.

## What Was Done

### Stormed Timeline 1

`docs/diagrams/timeline-1-events.puml` holds twenty-three domain events for one
job, drawn with the `ddd:event-storming` library. Every sticky was interrogated
one at a time, left to right.

Three came off the board, each for a different reason. The watch events —
`WatchLost`, `WatchAbandoned`, `RunRejoined` — were plumbing: polling for an exit
file is how we find out a run ended, not a thing the business reacts to. The
operator had assumed "watching" meant attaching to a running session to steer it,
which `claude -p` does not support at all; steering means stopping the run and
starting another. `BranchUrlReturned` came off because the URL is derivable from
the repository and the branch name the moment the branch is pushed, so it is a
projection rather than a happening. `WorkerDestroyed` came off as infrastructure —
nothing in the journey asks for it.

Several names did not survive being written in CamelCase, which was the operator's
technique and it worked. `AllowanceRead` fell because "read" could be a verb or a
noun and the name did not say. `NoCommitsFound` fell because it named an absence.
`RepositoryUpdatedFromCache` fell because "from cache" is mechanism. `BranchCut` is
still on the board with the same fault as `AllowanceRead` — "cut" is its own past
participle — and was caught too late to fix.

The reasoning behind every name lives in `docs/developer/job-model-decisions.md`,
and the definitions in `docs/timeline-1-events.org`. Both are still uncommitted.

### Found where the model and the release disagree

Contrasting the board against `release-1.md` produced four gaps and three
excesses. The board had no events for framing the work, for the account of the
night, for a run stopping on a human decision, or for a cloud-spend ceiling. It
had pool events, deferral and multi-repository containers that release one does
not want yet.

Underneath both was a definition problem: a Run was defined as one `claude -p`
invocation, and release one put a ralph loop above the line. Either every loop
iteration is a Run, or the loop lives inside one and the definition stops naming
the thing barbarosa controls.

### Settled where the loop lives, and what runs it

The operator's requirement — *my sole interaction should be "work on this socrates
spec", and then it runs in the background on different machines* — decided it. The
loop cannot live in the chat session, because that session dies with the laptop.
It could live on the worker, but one worker is one machine. So it belongs in
barbarosa's control plane, which makes barbarosa the orchestrator; there is one
MCP server, and "orchestrator" as a separate component was my invention from a
loose reading of the operator's sentence.

The control plane is mechanical rather than an agent. The strongest argument is
measured: it guards the capacity window, and an agent guarding it spends the
resource it rations — which is precisely what contaminated a third of the
calibration readings. Almost nothing in the loop needs judgment either, since
beads already does dependency-aware ready detection. Judgment belongs either side
of the loop: turning a spec into tickets, and reading the morning account.

### Ran a review round, six comments

The operator reviewed the product-manager documents through tuicr. Two comments
were about the overview restating each document's contents rather than its
purpose, and about a section explaining where the directory name came from; both
were straightforward. Two more asked for identifiers: `DVRY1` to `DVRY4` on the
discovery findings with per-discovery dates, and explicit `RSK` and `SPK` series.

The identifier comment needed a judgement I could not get answered before the
review closed. `SPK` collided with the live `S` series, which is cited in five
handoffs and in directory names. I renamed the series in the live register with
numbers unchanged, so `S6` and `SPK6` are the same spike, and left dated documents
as written. Two risks had no spike behind them at all, so `SPK11` and `SPK12` were
defined: cloud spend has never been measured, and the weekly window is still
unsized.

The sixth comment was review-level — file documents by role — and the operator
implemented it concurrently, which is how `product-owner/` became
`product-manager/` mid-edit. I stopped before committing rather than sweep a
staged restructure into my own commit.

### Cut release one to the experiment it is

Four changes, in `99b08d7`.

RSK4 names the dispatcher having no home, held shut by A17 and settled by SPK13.
SPK13 belongs beside SPK6: it is cheap, needs no credential, and until it reports
back every other spike is measuring a night that might not have run.

Working a backlog in a loop and spreading it over several machines moved below the
line. One ticket on one machine answers whether the night is safe; both of those
answer whether it is useful. They are recorded as cuts rather than omissions, with
the reason written down, because a cut with no reasoning gets quietly restored.

The interaction card said "tell an agent to work on the spec", which was written
before the loop's home was settled. It now says the operator talks to a Claude
session that calls barbarosa once.

Release one is named an MVPe rather than a minimum viable solution. That changes
the success test: a night where the scoped credential refuses a force-push, the
ceiling stops the run, and nothing useful is written is a pass, because the box
holding is the question. Read as a release, the same night looks like a failure.

## What's Next

- **Run SPK13 first, then SPK6.** The dispatcher needs a home before any night can
  be measured.
- **Then the release-one build order** in `docs/product-manager/release-1.md`.
- **Commit the three storming artifacts** before starting the PoC —
  `docs/developer/job-model-decisions.md`, `docs/timeline-1-events.org`,
  `docs/diagrams/`.
- **Append a `spike-weekly` row at each session boundary.** SPK12 needs elapsed
  days rather than work.

## Gaps

- **The storming artifacts are uncommitted**, all marked in progress. They are one
  body of work and the operator chose to switch to building before they landed.
- **`BranchCut` keeps a name we rejected elsewhere.** "Cut" is its own past
  participle, so the sticky reads either as a verb or as a noun phrase — the same
  fault that killed `AllowanceRead`. `BranchCreated` was proposed and not applied.
- **The branch unit was reopened and not closed.** A branch per job would mean
  twenty PRs after an overnight run of twenty tickets, which the operator rejected.
  The conclusion reached was a branch per feature that jobs append to, with beads'
  dependency graph deciding the grouping, but nothing on the board or in the
  documents records it.
- **`SPK11` and `SPK13` have shapes I proposed, not shapes the operator wrote.**
- **The board's layout is solver-driven.** The tail sits on a lower row starting at
  the left rather than continuing rightward, which is legible but not correct.

## Skills and meta

### Skills used

- `ddd:event-storming` — the board — its `puml-syntax.md` warning that a second
  `$Command` in a block is silently dropped was the kind of detail worth reading
  before writing.
- `patton-story-mapping` — assessing release one — the slicing rule ("cut away what
  isn't needed for a named outcome") is what identified the loop and the second
  machine as scope creep.
- `preview` — showing renders — caught a broken board that a PNG check had passed.
- `writing:author` — `job-model-decisions.md` and `timeline-1-events.org` — its
  reference-guide ordering (mechanism before consequence) shaped the second.
- `mermaid-diagram`, `tuicr`, `writing:handoff`.

### Steering

- **The operator rejected two diagrams before the third worked.** The first had
  empty boxes and no horizontal reading order; the second read left to right but
  strung alternatives out as a false sequence. Rendering a PNG to check the SVG was
  the error — a browser rasterizes `foreignObject` fine and every other viewer does
  not.
- **The operator caught two events that were never interrogated**, `BranchUrlReturned`
  and `BranchCut`, both inherited from my first draft and carried through every
  pass unexamined. A walk-through that starts from an existing draft inherits its
  assumptions silently.
- **The operator twice named metaphors and jargon I had not noticed using** —
  "harvest" as a phase name, then "spine" and "lane" without defining them. Both
  were mine, neither was domain language.
- **My "twenty branches is the correct amount of ceremony" was wrong** and the
  operator said so plainly. I had treated the job as the review unit; it is the
  feature.

### Meta

- **The mermaid-diagram skill's default theme produces SVGs with unlabelled nodes.**
  It sets `flowchart.htmlLabels: false`, which Mermaid ignores — only the top-level
  `htmlLabels: false` works. Proved on a two-node test: theme alone gave 4
  `foreignObject` and 1 `<text>`; top-level gave 0 and 3. Every SVG from that skill
  has the defect.
- **PlantUML never emits a background rect**, only a CSS `style` attribute on the
  root `<svg>`, so its diagrams render transparent in viewers that ignore it. The
  `ddd` renderer inherits this. A one-line injection fixes it and does not survive
  a re-render.
- **Notes on an event-storming board are a trap.** Five accumulated decisions grew
  into nodes the layout engine had to place, and the timeline stopped reading left
  to right. Decisions belong in prose beside the board, not on it.
- **Contrasting two artifacts built by different techniques found more than either
  did alone.** The board and the release slice were both internally consistent and
  disagreed with each other in four places, and one of those disagreements was a
  risk neither had named.
