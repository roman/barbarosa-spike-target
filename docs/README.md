# barbarosa documentation

The repository's [README](../README.md) is the front door. It describes the
whole project rather than one role's view of it, and it is what a newcomer
should read first.

Everything below it is filed by the role that would go looking for it, so a
perspective can be read end to end.

| Directory | Whose perspective | What it answers |
|-----------|-------------------|-----------------|
| [product-manager/](product-manager/) | Product manager | What to build, why, in what order, and what is still unproven |
| [developer/](developer/) | Developer | How the machinery works and why it was built that way |
| [spikes/](spikes/) | Developer | What a spike ran and what it measured |
| [handoffs/](handoffs/) | Whoever picks the work up next | What happened in a working session, dated |

## Four kinds of document, and how they age

Role decides where a document is filed. Kind decides how much to trust it and
who has to maintain it. The two are independent.

**Live registers** carry open questions and go wrong the moment reality moves,
so someone has to close entries as they stop being true.
[risks-and-spikes.md](product-manager/risks-and-spikes.md) holds what is not yet
proven about the product. [known-gaps.md](developer/known-gaps.md) holds what is
weak in the machinery that already exists.

**Explanations** describe how something works today and why it was built that
way. They change when the code changes. Most of `developer/` is this.

**References** are looked up rather than read.
[spike-run.md](developer/spike-run.md) is the only one, and it is deliberately
long.

**Records** are closed and never edited again — a spike that reported back, a
session that ended, a register that was superseded. That is all of `spikes/`
and `handoffs/`, plus `product-manager/archive/`. When a record turns out to be
wrong, the correction goes in a live document rather than into the record.

Status lines appear on live registers and records, where the state is the
content. Explanations and references carry none: a status line on a document
that describes today is a second thing to keep true.

## Filing a new document

Ask which role would go looking for it, not which role wrote it. A note on
credential injection belongs in `developer/` even when a product decision
prompted it, because the developer is who needs it later.

When a document belongs to no role — a whole-project statement — it stays at
the repository root. Resist inventing a directory for a single file.

`spikes/tasks/` holds the prompt files handed to sessions during a spike. They
are inputs to a run rather than documents, kept so a measurement can be traced
to the text that produced it.

## Naming a file

A spike record is `spk<NN>-<what-it-settled>.md`, with the number zero-padded so
the directory sorts in spike order. The prefix is always `spk`, including for
the five spikes written as bare `S` before 2026-08-08.

Everything else is named for its subject as a noun — `worker.md`,
`allowance.md`, `push-credential.md`. No metaphors, no articles, and no phrases:
a reader scanning a directory listing should be able to guess what is inside
from the name alone.

`spikes/tasks/` is the exception, and deliberately. Each filename stem is the
run label recorded in the committed ledger rows, so renaming one breaks the
trace from a measurement back to the text that produced it.
