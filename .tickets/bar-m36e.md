---
id: bar-m36e
status: open
deps: []
links: []
created: 2026-08-09T07:44:30Z
type: epic
priority: 0
assignee: Roman Gonzalez
tags: [release-1]
---
# Release one: prove the box holds

## Context

barbarosa is meant to work overnight while nobody watches. Nobody has tried it.
Every run so far had you answering permission prompts.

Release one is an experiment, not a release. Patton separates two things that
both get called an MVP. A minimum viable solution is the smallest release that
achieves an outcome for a real user. A minimum viable product experiment is the
smallest thing that proves or disproves an assumption. This is the second kind.

## Problem

Four things can ruin an unattended night: push rights going wrong and taking a
repository with them, a cloud bill that runs away, a week of allowance burnt for
nothing, and a dispatcher that stops when the laptop does. Only the first cannot
be undone.

Whether the work is any good is a separate question, and you have partly
answered it. Supervised runs against socrates produced useful output several
times. Proving output quality on a machine that can still delete a repository
puts the unrecoverable failure last, so the machinery goes first.

## What this changes about done

Work quality is out of scope. You may well throw away everything the first
night writes. A night where the scoped credential refuses a force-push, the
ceiling stops the run, and nothing useful gets written is a pass. Whether the
box holds is the question you are asking. Read as a release, that same night
looks like a failure.

## Definition of done

- One night runs with the lid closed, and no guard is breached.
- The morning tells the difference between "produced nothing" and "produced
  something".
- A8, A9, A15, A16 and A17 all have answers in the register.

## Where this comes from

- `docs/product-manager/release-1.md` — the whole ticket. Target outcome, the
  guard table, the build order, and what sits below the line.
