---
id: bar-y282
status: open
deps: [bar-bwby]
links: []
created: 2026-08-09T07:45:06Z
type: task
priority: 0
assignee: Roman Gonzalez
parent: bar-m36e
tags: [spike, release-1, rsk4]
---
# SPK13: Give the dispatcher a home that is not the laptop

## Context

Something has to hand a job to a worker and stay alive until that job is
done. The documents call it the control plane, or the dispatcher.

No document says what machine it runs on.

## Problem

If the dispatcher runs on the laptop, it dies when the lid closes and no job
runs. The morning then shows no damage, no bill, and no work.

That is the same morning a good night produces — one where the job ran and a
safety limit stopped it before it did anything expensive. A broken setup and a
working one leave the same evidence, so the broken one reads as a pass. A guard
that was never tested did not hold; it was never asked.

Every other spike sits on top of this one, because each is measuring a night
that may never have happened.

The work is cheap. It needs no credentials and no new safety machinery, which
is why it runs alongside SPK6 instead of queueing behind it.

## What is not yet decided

What the dispatcher runs on. A cloud VM, an always-on machine at home, or
something else. Nobody has picked one, and this ticket is where that gets
picked.

The shape below was proposed by an assistant and has not been agreed by the
operator. Check it is the right test before building to it.

## Definition of done

- A job is dispatched, and its start time falls **after** the laptop lid
  closed. A job started before the lid does not count: the worker already
  survives a closed connection on its own, under `setsid`
  (`docs/developer/worker-vm.md`), so an early start proves nothing about the
  dispatcher.
- The account of the night carries that job, with its start time. The account
  is the evidence, and the harness writes it — not the session.
- A17 gets its answer written into
  `docs/product-manager/risks-and-spikes.md`, and leaves the live register.

## Where this comes from

- `docs/product-manager/risks-and-spikes.md` — A17 is the belief under test,
  RSK4 is what goes wrong, SPK13 is this work.
- `docs/product-manager/release-1.md` — build order, step 3.
