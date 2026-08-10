---
id: bar-uixt
status: open
deps: []
links: []
created: 2026-08-09T07:45:32Z
type: chore
priority: 3
assignee: Roman Gonzalez
tags: [job-model]
---
# Rename BranchCut on the timeline-one board

## Context

Storming on 2026-08-08 rejected `AllowanceRead`, because "read" can be a verb
or a noun and the sticky does not say which. `BranchCut` has the same fault:
"cut" is its own past participle. You proposed `BranchCreated` during the
session and never applied it.

## Problem

The event survived because it came from a first draft and rode through every
pass unexamined. It still sits on the board under a name the same board
rejected elsewhere, which makes the naming rule look optional.

## Definition of done

- The board, the event definitions and the decision record carry one name.
- The reasoning sits beside the other naming decisions, so the next reader does
  not reopen it.

## Where this comes from

- `docs/handoffs/2026-08-08-1705-job-model-stormed-release-one-cut-to-an-experiment.md`
  — recorded as an open gap.
- `docs/diagrams/timeline-1-events.puml`, `docs/timeline-1-events.org`,
  `docs/developer/job-model-decisions.md` — the three places the name appears.
