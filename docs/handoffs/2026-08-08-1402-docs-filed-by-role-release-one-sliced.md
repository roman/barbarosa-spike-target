# Docs filed by role, and release one sliced to prove the box holds

This session started outside the repository, converting Jeff Patton's *User
Story Mapping* into a skill, and used that skill to interview the operator about
barbarosa. The interview produced three things the repository did not have: a
statement of what release one is for, a register of what is still unproven about
it, and a reason to file documents by the role that reads them.

The finding worth carrying forward is that the socrates spec is doing three jobs
at once. It generates the ticket backlog, steers the unattended agent mid-run,
and supplies the evidence that the work is done. A thin spec does not fail in
one place at three in the morning; it fails in all three at once. Spec quality
is the highest-leverage variable in the system and nothing measures it.

## What Was Done

### Built the story-mapping skill

`~/.claude/skills/patton-story-mapping/` — nineteen chapter summaries, a
glossary, a patterns file, and a cheatsheet, generated from the PDF by
`book-to-skill`. One file departs from that skill's template: `interview-guide.md`
holds six session types with their question sequences, because the operator's
stated purpose was to be interviewed rather than to read about interviewing.
Three supporting files exceed the template's token caps, which was a deliberate
trade of budget for technique detail.

### Ran a mapping session on the primary journey

The journey mapped as: frame the work, hand off, run unattended, find out what
happened, decide. The failure path returns to the spec rather than to the agent
or the prompt, which is what makes the spec the control surface rather than the
input.

Two smaller findings came out of the same conversation. The morning presentation
is load-bearing rather than decorative — it is the only thing that makes
"review the architecture, not the diff" survivable, and without it the review
cost that motivated the project returns. And the morning evidence already exists
in two halves worth keeping apart: outcomes written against a ticket before the
work starts are evidence, while the ralph loop's per-session handoffs are
narrative written by the party under review.

The second use case — point an agent at a repository and get back a report of
improvements — was trashed on the grounds that auto-mode already handles it.
It is recorded as DVRY4 so it is not rediscovered as a fresh idea.

### Sliced release one

Release one proves the box holds, not that the work is good. It gives up merging
into trancada entirely: the code produced on the first night gets looked at and
probably discarded.

The operator chose machinery risk over product risk, which was the right call
for a reason I had wrong. I had flagged "unattended output is worth reviewing"
as untested; it is the *unsupervised* half that is untested, because supervised
runs with socrates have already produced useful work several times.

The three guards are not equivalent, and the asymmetry sets the build order.
Cloud spend and the weekly allowance can each be lost once and recovered.
Repositories destroyed through push privileges cannot. That is why SPK6 comes
first and why the release proving containment precedes the release proving the
work is any good.

### Filed the documents by role

`docs/README.md` states the rule and the test that resolves it: ask which role
would go looking for a document, not which role wrote it. `product-manager/`
answers what to build and why; `developer/` answers how. `vision.md` and
`brief.md` stayed at the top level as whole-project documents.

The risk register gained a live/archive split at the same time. A register whose
spikes have reported back moves to `archive/` under the date its phase closed,
and the live file holds only open questions. Two sections of the old register
were standing rules rather than settled questions — the Terms of Service
boundary and the containment analysis — so the first was carried forward
verbatim and the second left in the archive with the live register pointing at
it.

### Gave the register a vocabulary

The operator wrote most of this during the review round. `RSK` numbers a risk —
an outcome bad enough to plan against, independent of cause — and sits above the
assumptions holding it shut. `SPK` replaced the bare `S` without changing any
number, so `S6` and `SPK6` name the same work. Cloud spend and the weekly
allowance became A15 and A16, closing two risks that had been named with nothing
behind them.

## What's Next

- **Run SPK6 before anything else.** It settles A8 and A9, and it is the only
  spike whose failure costs something that cannot be rebuilt.
- **Then the release-one build order** in `docs/product-manager/release-1.md`:
  hard ceilings, then a run that survives the lid closing, then a minimal
  account of the night.
- **Decide where `timeline-1-events.org` and `diagrams/` belong.** The filing
  discussion argues for `developer/`, alongside `job-model-decisions.md`.
- **Append a `spike-weekly` row at each session boundary.** SPK12 needs elapsed
  days rather than work, so it costs nothing to leave open.

## Gaps

- **Three storming artifacts are uncommitted**, all marked *in progress*:
  `docs/developer/job-model-decisions.md`, `docs/timeline-1-events.org`, and
  `docs/diagrams/`. They are one body of work and committing part of it would
  have been worse than committing none. Two link edits ride along in the working
  tree — `job-model-decisions.md` now points at `../diagrams/`, and the org file
  points at `developer/job-model-decisions.md` — and both change again if the
  timeline moves.
- **`vision.md` and `brief.md` were left at the top level** against a strict
  reading of "file everything by role". The reasoning is written into
  `docs/README.md` rather than left implicit, but it is a call worth revisiting.
- **SPK7 through SPK12 have shapes I proposed, not shapes the operator wrote.**
  SPK6 is the one I would defend.
- **`docs/reference/inventory.md` lists `developer/job-model-decisions.md`**,
  which is not yet tracked. It resolves when that file is committed.

## Skills and meta

### Skills used

- `book-to-skill` — converting the Patton PDF — produced the skill the rest of
  the session ran on.
- `patton-story-mapping` — the interview — the `interview-guide.md` added for
  this purpose is what the session actually used, not the chapter summaries.
- `writing:author` — the product-manager documents — its rule about anchoring
  every concrete claim to source material is what caught the invented mechanism
  described below.
- `ddd:reference` — a question about which role owns event storming — the
  routing file's instruction to open the chapter before answering was load-
  bearing; the answer inverted the expected one.
- `herdr:meat-review` — one review round, six comments, all addressed.

### Steering

- **The operator interrupted the first write-up to ask what document types were
  being produced.** Stopping to explain the information architecture before
  writing was better than producing files and explaining afterwards.
- **The operator asked me to delete the story map** after I had written it while
  saying it was the weakest artifact of the three. Writing something I had
  already argued against was the error; the deletion was the correction.
- **The operator chose "fresh start at 1" for the identifier scheme**, and the
  question I asked had conflated two series. `RSK` is new so it starts at 1;
  `A` and `SPK` keep their numbers. The answer was correct and my question was
  not.
- **The operator edited the files concurrently during the review round**, which
  meant four of the six comments were already actioned by the time I read them.
  Re-reading before editing is what stopped me overwriting that work.

### Meta

- **Not reading the repository's own documents before interviewing was a
  deliberate choice that had a real cost.** The intent was to avoid reflecting
  the operator's existing framing back at him, which is the point of the
  technique. But the containment analysis already on disk answered the
  push-privileges question more precisely than the one-line verbal summary the
  interview produced, and I wrote the weaker version into `release-1.md` before
  discovering it. The technique is still right; the fix is to read the
  repository *after* the interview and before writing anything.
- **The first link check gave a clean result it had not earned.** It matched
  only `.md` targets, so it missed `job-model-decisions.md` pointing at the
  `.puml` board — a link my own move had broken. That surfaced only because I
  opened the file for another reason. A checker that cannot fail on the file
  types actually present is worse than no checker, because it stops you looking.
- **A written story map was the wrong artifact and I wrote it anyway.** Patton's
  own argument is that a map is a conversation aid and reads as a vacation photo
  to anyone who was not in the session. The findings survived; the map did not,
  and it should not have been written.
