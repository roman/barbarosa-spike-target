---
id: bar-mdtp
status: open
deps: []
links: []
created: 2026-08-09T07:45:32Z
type: chore
priority: 3
assignee: Roman Gonzalez
tags: [job-model]
---
# Write down what a branch is a branch of

## Context

Storming on 2026-08-08 reopened what a branch corresponds to, and you settled
it in conversation: a branch per feature that jobs append to, with the ticket
tracker's dependency graph deciding which jobs group together. The review unit
is the feature, not the job.

You rejected a branch per job, because an overnight run of twenty tickets would
produce twenty pull requests.

## Problem

None of that is written down. It is not on the board, not in the event
definitions, and not in the decision record. A conclusion that lives only in a
conversation gets re-litigated, and whoever builds it builds the version they
remember.

It also has teeth soon. Whatever release one produces on its first night lands
on a branch, and nothing says which one.

## Definition of done

- A named document states what a branch corresponds to, why you rejected the
  job as the unit, and what decides the grouping.
- The timeline-one events agree with it.

## Where this comes from

- `docs/handoffs/2026-08-08-1705-job-model-stormed-release-one-cut-to-an-experiment.md`
  — recorded as an open gap, with the reasoning.
- `docs/developer/job-model-decisions.md` — where the decision belongs.
