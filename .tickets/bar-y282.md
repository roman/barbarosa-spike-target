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

## Notes

**2026-08-10T04:43:38Z**

Decided 2026-08-09: both the dispatcher and the worker move to a DigitalOcean VM. The reasoning is that a local VM has now been tested as far as it can be, and provisioning the machine is itself part of the workflow under test. This widens the ticket: it is no longer only 'where does the dispatcher live' but 'what has to stay awake for a night to happen', and the answer is that nothing on the laptop does. Consequence for the guest image: nix/modules/nixos/worker.nix imports ${inputs.nixos-lima}/lima.nix, which is Lima-specific and cannot travel. What does travel is the rest of that module, which is the package list and the nix settings. nixos-generators has a DigitalOcean format, so the change is likely a format swap plus dropping the lima import rather than a rewrite. Also changes the threat model rather than keeping it: lima.yaml's containment (nothing mounted, no port forwarding, no host DNS) existed to protect the laptop from the guest. A droplet has no laptop to protect, and gains a public address, an SSH surface and a bill.
