---
id: bar-srbh
status: open
deps: [bar-y282, bar-y2ag, bar-qadv]
links: []
created: 2026-08-09T07:45:32Z
type: feature
priority: 1
assignee: Roman Gonzalez
parent: bar-m36e
tags: [release-1]
---
# Run one ticket end to end with the lid closed

## Context

This is the night the experiment is about. Everything before it builds a piece
of the box. This is where you shut the box with something inside it.

The interaction is one sentence long. You ask a Claude session to work a spec,
that session calls barbarosa once, and barbarosa dispatches a single ticket to
a single worker. Then the lid closes.

## Problem

By the time this ticket starts, each guard has held on its own. None of them
has held overnight, together, with nobody watching. A credential that survives
a test and a ceiling that fires on demand are not the same as a night that ran
unsupervised and came back intact.

In the morning something has been produced, or nothing has, and either is a
result. A night nobody can read is not.

## Deliberately not in scope

Working a backlog in a loop, and spreading work over several machines. You want
both, and both are what make barbarosa useful rather than safe. They are cuts
rather than omissions, written down with the reason so nobody quietly restores
them.

Do not build a loop here. It would put a variable inside the experiment, and
the dispatcher for release one is meant to be mechanical: read one ticket,
dispatch it, stop.

## What is not yet decided

Which ticket, and from which spec. You name socrates elsewhere, but nothing
says which piece of work feeds the first night. Pick something too large and
the result hides behind an unfinished job.

An assistant wrote the check below. You have not agreed to it.

## Definition of done

- With the laptop shut, one ticket is read and run on a worker, and the run
  leaves a branch behind.
- No guard is breached during the run.
- The account of the night (bar-bwby) says which of those two things happened,
  without you opening the transcript.

## Where this comes from

- `docs/product-manager/release-1.md` — target outcome, the above and below the
  line table, and build order step 5.

## Notes

**2026-08-09T18:33:57Z**

Build order renumbered: this is now step 5, and the account of the night (bar-bwby) is step 2. Reaching this ticket implies the account already exists.
