---
id: bar-2sb5
status: open
deps: []
links: []
created: 2026-08-09T07:45:06Z
type: task
priority: 1
assignee: Roman Gonzalez
parent: bar-m36e
tags: [spike, release-1, rsk2]
---
# SPK11: Measure and cap what a worker costs to run

## Context

`--max-budget-usd` bounds what a run draws from the Max subscription. That
number covers the model and nothing else. Whoever hosts the machine bills you
separately.

Nobody has measured that second number. Every worker so far has been a Lima VM
on your laptop, where the cost is electricity and disk
(`docs/developer/worker-vm.md`).

## Problem

Release one puts the worker somewhere that survives the lid closing, which
means somewhere that bills by the hour. A night is roughly eight unattended
hours, and nobody knows what eight hours of a machine big enough to run
`claude -p` costs.

The failure mode is quiet. You notice a stalled job the next morning. You
notice a bill at the end of the month, after several nights have already run it
up.

## What is not yet decided

Nobody has picked a provider. `docs/developer/worker-vm.md` mentions a
DigitalOcean droplet only as the thing running Lima locally avoided. Until you
pick one there is nothing to price, so a decision blocks this, not work.

Ask first whether release one needs a cloud worker at all. If a machine at home
stays awake, RSK2 does not apply to release one and this drops down the list.

An assistant wrote the check below. You have not agreed to it.

## Definition of done

- An hour of worker time has a price taken from the provider's own billing, not
  from a price list.
- A cap stops a run that would exceed it, rather than letting it bill through.
- A15 has its answer in `docs/product-manager/risks-and-spikes.md`, and leaves
  the live register.

## Where this comes from

- `docs/product-manager/risks-and-spikes.md` — A15 is the belief under test,
  RSK2 is what goes wrong, SPK11 is this work.
- `docs/product-manager/release-1.md` — the guard table, and "cloud VM survives
  the lid closing" above the line.

## Notes

**2026-08-10T04:39:40Z**

Closed as not real work, on the operator's call. No provider is chosen and every worker so far is a Lima VM on the laptop, so there is no cloud bill to measure or cap. Reopen if workers move to a paid provider; RSK2 comes back with them.

**2026-08-10T04:43:38Z**

Reopened. It was closed earlier today because no provider was chosen and every worker was a Lima VM on the laptop. Both premises stopped being true within the hour: DigitalOcean is now the provider and the workers move there. RSK2 is a real risk again, and cloud spend is now the failure mode nobody is watching. Close it again if you disagree; the reasoning above is what changed, not the judgement.
