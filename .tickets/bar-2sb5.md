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
(`docs/developer/worker.md`).

## Problem

Release one puts the worker somewhere that survives the lid closing, which
means somewhere that bills by the hour. A run is roughly eight unattended
hours, and nobody knows what eight hours of a machine big enough to run
`claude -p` costs.

The failure mode is quiet. You notice a stalled job when you next look. You
notice a bill at the end of the month, after several runs have already run it
up.

## What is not yet decided

Nobody has picked a provider. `docs/developer/worker.md` mentions a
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

**2026-08-12T06:56:27Z**

First measured DigitalOcean cost readings, from the SPK13 boot proof (docs/spikes/spk13-unattended-run.md). Compute: a s-1vcpu-2gb droplet alive 236s cost $0.00117 at $0.0179/hr. That is not the interesting number. Standing storage was already running before this ticket started: nixos-snapshot 4.73GB ($0.28/mo), nixos-2505 1.72GB ($0.10/mo), both dated 2025-10-23 and tracked by nothing, plus a Spaces subscription at $5.00/mo flat holding 0.5GB against the 250GiB it includes. Images and snapshots bill at $0.06/GB/month. So about $5.38/mo has been running since October unnoticed, and the Spaces base is 93% of it. This ticket is written around compute running away during a run. Every dollar DigitalOcean has actually taken from this project so far went on idle storage instead. The idle Spaces subscription alone costs more per month than 35 eight-hour runs of compute. Whatever this ticket builds has to cap standing artifacts, not only running ones, and destroying a droplet clears none of them.

**2026-08-12T07:41:00Z**

Cleanup done 2026-08-12. Deleted nixos-snapshot (4.73GB), nixos-2505 (1.72GB), both Spaces objects, the rg-nixos-images bucket and its access key. Standing DigitalOcean spend went from $5.54/mo to $0.16/mo, which is the one retained worker image. Image hosting moved to Cloudflare R2, where 661MB sits inside a 10GB free tier at $0.00, and DO importing from an R2 presigned URL is proven (553s, against 252s from Spaces). Two billing facts worth keeping: Spaces prorates hourly, and deleting the last bucket ends the subscription by itself with no separate cancellation step. One loose end: the Spaces access key DO00WHPWVJKK8UZPXRAQ cannot be confirmed deleted, because once the last bucket goes the /v2/spaces/keys API returns 404 for both list and delete. It has nothing left to authenticate against.

**2026-08-29T20:54:36-07:00**

The cap mechanism is implemented. `spike-dispatch --max-cloud-seconds` starts
one absolute deadline before the orchestrator create request. A local watchdog
covers creation and boot. A watchdog baked into the image takes over before
repository seeding and deletes the named worker before it deletes the
orchestrator. The ticket remains open until a live run reaches the deadline and
DigitalOcean billing confirms the bound.
