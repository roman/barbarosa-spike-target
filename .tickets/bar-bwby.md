---
id: bar-bwby
status: open
deps: []
links: []
created: 2026-08-09T07:45:07Z
type: feature
priority: 0
assignee: Roman Gonzalez
parent: bar-m36e
tags: [release-1]
---
# A minimal account of the night

## Context

Release one asks whether the machine can be left alone overnight without doing
damage. Answering that in the morning needs a record of what happened while
nobody was watching.

This started life as the last step of the build order, on the reading that its
job is to present the night's work. It is now the second step, because that
reading was wrong.

## Problem

Without a record, a night that never started looks exactly like a night that
ran and was stopped safely. Both mornings show no damage, no bill and no work.
The experiment then reports a pass it never earned.

That makes the account the instrument, not the summary. Every other step in
release one is read through it: whether a guard stopped a run, whether a run
happened at all, whether the dispatcher outlived the lid.

The harness has to write it, not the session. The session is the party under
review, and the wrapper already counts commits rather than trusting the fetch
for that reason (`docs/developer/worker-vm.md`). Everything release one needs
is something the harness knows without asking the session: when the job
started, why it stopped, how many commits came back.

A11 — whether a ticket's stated outcomes are checkable from outside the
session — is a different and harder question. It belongs to SPK8 and is not
needed here.

## Definition of done

- After a run, one artifact says when the job started, why it stopped, and
  whether it left commits.
- Every field is written by the harness. Nothing in it is taken from the
  session's own account of itself.
- The artifact exists for a run that failed and for a run that produced
  nothing. An account that only appears on success cannot distinguish the two
  cases it exists to distinguish.
- Reading it does not require opening the transcript.

Presentation of what changed, how to browse a diff, and a demo are all below
the line for release one. Minimal is the requirement, not a compromise.

## Where this comes from

- `docs/product-manager/release-1.md` — target outcome, and build order
  step 2.
