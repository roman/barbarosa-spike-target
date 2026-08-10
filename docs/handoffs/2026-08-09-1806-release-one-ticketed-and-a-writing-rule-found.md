# Release one is ticketed, and the ticket prose found a writing rule

This session turned the release-one plan into ten tickets under `tk`, and the
build order changed while it happened: the account of the night moved from last
to second, because it is the instrument the other steps are read with rather
than a summary of them. That reordering was the operator's, made mid-session
against a draft that had it in the old place.

The other half of the session was accidental. Writing the tickets exposed a
prose fault worth a rule — a decision with no decider, wearing the document that
recorded it — and that became a change to the `writing` plugin in minerva, then
a review pass over all seventeen of its documents.

Both are committed. barbarosa has no remote; minerva and zoo.nix are pushed.

## What Was Done

### Ticketed release one

`tk` was already installed and barbarosa had no `.tickets/` directory, so this
opened one. Ten tickets under the epic `bar-m36e`: four spikes that settle the
guards, three build steps that follow them, and two chores left from storming
the job model.

The dependency graph is the useful part. `bar-y2ag` (SPK6, the scoped push
credential) and `bar-bwby` (the account of the night) are the ready P0s.
`bar-y282` (SPK13, the dispatcher's home) is blocked on `bar-bwby`, which is the
reordering expressed as a dependency: the account is what proves a job started
after the lid closed. `bar-zt6t` (SPK12) opens in progress, because it needs
elapsed days rather than work.

Every ticket names what is still undecided and marks which checks were proposed
by an assistant rather than agreed. That convention came from the operator's own
rewrite of `bar-y282`, not from the skill.

### Reordered the build order, and the register with it

`release-1.md` had the account of the night as step five. The operator rewrote
the section mid-session to put it at step two and the dispatcher at step three,
proved by an account whose start time falls after the lid closed.

That left `risks-and-spikes.md` claiming SPK13 "belongs next to SPK6 rather than
after it", which no longer described the plan. It now says why SPK13 comes early
and why it cannot come before the account. Both changes are in `f1889a1`.

### Tried ASD-STE100 on a ticket, and measured it

The operator asked for one ticket in Simplified Technical English. It killed
four idioms and capped every sentence at twenty words. It also made the ticket
longer — 448 words became 475 — because the twenty-word cap splits sentences and
each split repeats a subject and an article.

Then the operator asked who "the archived register" was. Nothing: a document had
been made the actor, because STE demands active voice with a named subject and
the sentence did not know who decided. The register records; the operator
decided, on 2026-08-07.

The ticket was reverted to its pre-STE text and rewritten with Zinsser's four
principles instead, landing at 431 words. Clarity, brevity and humanity all
paid. The twenty-word cap paid nothing.

### Turned that finding into a rule in minerva

The missing-actor fault went into `prose-fundamentals.md` under *characters as
subjects*, where the "who is doing what?" test already lived. The three skills
that consume it — ticket, handoff, pr — each carry only their own variant, since
one shared home avoids two copies drifting.

That amendment contradicted a stated policy in the same file, which said Zinsser
was left out because "prefer the active voice" is already the default. This
session falsified that for tickets. The paragraph now says the composition
slogans are out of scope, and the actor rule stands on its own without invoking
Zinsser to justify itself.

A meat review through herdr closed with no comments.

### Cut 122 lines from the writing plugin

Three `prose-critic` agents read all seventeen documents in parallel. The
dominant fault was one thing repeated: the skills and the reviewing agent
re-teach what the shared references already carry, so a rule has two homes.

The larger deletions were the 24-tell navigation table (an agent cannot click an
anchor in a file already in its context), the splitting rules restated inside
the ticket skill directly under the pointer to `splitting.md`, and the
pull-request rubric restated inside `prose-critic.md` in a thinner form than the
`anatomy.md` it already loads. Sycophancy merged into collaborative artifacts,
which renumbered the ceremony tells from 21-24 to 20-23; nothing outside the
file cited them.

Two contradictions also went. `handoff/references/template.md` told the writer
to put "None known." under Gaps while `handoff/SKILL.md` forbids exactly that,
and both files load together. The worked dialogue in the ticket skill's
`anatomy.md` is two exchanges, not the four its commentary claimed.

Six `**Problem:**` lines in the tells catalog hid their actor, which is the
fault that catalog prohibits under subjectless fragments.

### Shipped it

minerva merged to master and pushed at `3c38922`. zoo.nix bumped the minerva
input to that revision and pushed at `2fe8cfd`; that bump also carries the
socrates skill revision an earlier session had left uncommitted in the lock.

## What's Next

- **Start `bar-bwby` or `bar-y2ag`.** Both are ready P0. `tk ready` lists them.
- **Append a `spike-weekly` row.** The series in `spikes/s1/weekly.jsonl` has had
  no row since 2026-08-04, and SPK12 differences them.
- **Decide whether SPK11 is work at all.** `bar-2sb5` records the question: no
  provider is chosen, and every worker so far is a Lima VM on the laptop.
- **Confirm the shapes of SPK11 and SPK13.** Both tickets say an assistant
  proposed them and the operator has not agreed.

## Gaps

- **Two uncommitted changes belong to an earlier session, not this one.**
  zoo.nix has `socrates.enable = true` on reiner plus its handoff, and minerva
  has `handoffs/2026-08-09-sentence-mechanics-and-ticket-skill.md`. Neither was
  swept into a commit here.
- **`prose-critic.md` carries 47 em dashes in 246 lines**, and the catalog it
  enforces calls em-dash overuse the most reliable single tell. Left alone
  because a purge is hundreds of subjective calls and would bury the rest of the
  diff.
- **Six `SKILL.md` H1 subtitles are Title Case**, three of them using the "X,
  Not Y" frame. Flagged as tell #17 by a reviewer; left alone because the tell
  targets section headings and title case in a document title is conventional.
- **The wider prose pass was not reviewed.** The operator judged seventeen
  documents too much to read and chose to catch problems as they surface in use.

## Skills and meta

### Skills used

- `writing:ticket` — drafting and repairing the ten tickets — its top rule,
  never invent what you were not given, is what produced the "proposed, not
  agreed" convention now in eight of them.
- `writing:handoff` — this document.
- `herdr:meat-review` — the minerva change — closed with no comments.
- `prose-critic` — four runs, one over the diff and three over all seventeen
  documents in parallel.

### Steering

- **The operator rejected STE for tickets after asking for it.** The measurement
  is the reason: 448 words became 475. The rule that costs is the twenty-word
  sentence cap, which fights compression rather than helping it.
- **The operator caught a document standing in for a person** — "who is the
  archived register?" — which is the finding the whole minerva change came from.
  I had introduced it while satisfying STE's active-voice rule.
- **The operator rewrote `bar-y282` and `bar-bwby` themselves** rather than
  accept my drafts, and the conventions in those two rewrites became the house
  style the other eight were rebuilt against.
- **The operator stopped the review at seventeen documents.** A pass that large
  is not reviewable, and the cost of reviewing it exceeded the cost of finding
  its faults in use.

### Meta

- **STE's active-voice rule manufactures false actors.** A passive sentence can
  be honest about an unknown actor; "the shape is already decided" claims
  nothing about who. STE forbids that construction, so it forces a subject into
  the slot, and the nearest noun is often the document. Every case in the
  reviewed set came from the STE pass.
- **A plugin's claim that a rule is "already the default" is testable, and this
  one was false.** `prose-fundamentals.md` excluded "prefer the active voice" on
  those grounds. The tickets written under that assumption were full of hidden
  actors, including in the tells catalog itself.
- **Three reviewers over disjoint file sets converged on one fault.** All three
  independently reported that the skills restate what the shared references
  carry. A finding that three separate contexts reach without seeing each
  other's output is worth more than one reviewer's confidence.
- **Two reviewers caught the same false claim in my own prose.** I had written
  that a rewrite was "shorter" when it was nine words against eight, inside a
  section about not inventing things.
