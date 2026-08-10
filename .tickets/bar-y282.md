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
# SPK13: Run a night on machines that are not the laptop

## Context

Something has to hand a job to a worker and stay alive until that job is
done. The documents call it the control plane, or the dispatcher.

No document said what machine it runs on. The ticket was opened to pick one,
and it asked only about the dispatcher.

That was too narrow. A worker is a Lima VM on the laptop, so it sleeps when the
lid does. Moving the dispatcher alone would have left the night dying exactly
as before, for a different reason.

## Problem

If the dispatcher runs on the laptop, it dies when the lid closes and no job
runs. The morning then shows no damage, no bill, and no work.

That is the same morning a good night produces — one where the job ran and a
safety limit stopped it before it did anything expensive. A broken setup and a
working one leave the same evidence, so the broken one reads as a pass. A guard
that was never tested did not hold; it was never asked.

Every other spike sits on top of this one, because each is measuring a night
that may never have happened.

## Decided

Both the dispatcher and the worker move to DigitalOcean, on 2026-08-09. A local
VM has been tested as far as it can be, and provisioning the machine is part of
the workflow under test rather than setup that precedes it.

The image format is settled and proven rather than assumed.
`nix/packages/worker-do-image.nix` builds a 661 MB gzipped qcow2 with
`claude-code` in its closure, using `nixos-generators`' `do` format. It is
marked provisional because it duplicates the package list from
`nix/modules/nixos/worker.nix`, which cannot be imported as it stands: that
module pulls in `${inputs.nixos-lima}/lima.nix`. Both images should end up
sharing one module and differing only in `format`, and that refactor belongs to
whoever starts this.

## What is not yet decided

Whether the dispatcher and the worker share a droplet or take one each. Sharing
is cheaper and couples the thing that must survive to the thing being contained.

How a droplet is created and destroyed, and by what. A droplet billed hourly and
forgotten is the failure SPK11 exists to catch, and `s-1vcpu-2gb` is $0.0179 an
hour.

What replaces the containment `lima.yaml` provided. Nothing is mounted, no ports
are forwarded and no host resolver is shared, all of which existed to protect
the laptop from the guest. A droplet has no laptop to protect. It has a public
address, an SSH surface, and a bill — a different threat model, not a smaller
one.

Whether the existing `nixos-2505` custom image is used as a base. It is NixOS
25.05 from October and this repo pins 25.11, so building fresh is closer to what
the decision asked for.

## Definition of done

- A job is dispatched, and its start time falls **after** the laptop lid closed.
  A job started before the lid does not count: a worker already survives a
  closed connection on its own, under `setsid`
  (`docs/developer/worker-vm.md`), so an early start proves nothing.
- No part of the run depends on the laptop being awake. That is the widened
  claim, and it is what the original ticket would have missed.
- The account carries that job, with its start time. The account is the
  evidence, and the harness writes it — not the session.
- A17 gets its answer written into
  `docs/product-manager/risks-and-spikes.md`, and leaves the live register.

## Where this comes from

- `docs/product-manager/risks-and-spikes.md` — A17 is the belief under test,
  RSK4 is what goes wrong, SPK13 is this work.
- `docs/product-manager/release-1.md` — build order, step 3.

## Notes

**2026-08-10T04:43:38Z**

Decided 2026-08-09: both the dispatcher and the worker move to a DigitalOcean VM. The reasoning is that a local VM has now been tested as far as it can be, and provisioning the machine is itself part of the workflow under test. This widens the ticket: it is no longer only 'where does the dispatcher live' but 'what has to stay awake for a night to happen', and the answer is that nothing on the laptop does. Consequence for the guest image: nix/modules/nixos/worker.nix imports ${inputs.nixos-lima}/lima.nix, which is Lima-specific and cannot travel. What does travel is the rest of that module, which is the package list and the nix settings. nixos-generators has a DigitalOcean format, so the change is likely a format swap plus dropping the lima import rather than a rewrite. Also changes the threat model rather than keeping it: lima.yaml's containment (nothing mounted, no port forwarding, no host DNS) existed to protect the laptop from the guest. A droplet has no laptop to protect, and gains a public address, an SSH surface and a bill.
