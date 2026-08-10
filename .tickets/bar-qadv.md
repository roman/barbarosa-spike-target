---
id: bar-qadv
status: open
deps: [bar-2sb5]
links: []
created: 2026-08-09T07:45:32Z
type: feature
priority: 1
assignee: Roman Gonzalez
parent: bar-m36e
tags: [release-1]
---
# Hard ceilings that stop a run dead

## Context

Two of the four ways a night goes wrong are a budget running out: money spent
on machines, and allowance drawn from the subscription. They are the same
problem wearing two hats, and only the first one you can solve by paying more.

Mapping settled on holding the work and resuming when the budget returns,
rather than aborting. Release one does not need that. A ceiling that stops the
run dead is enough, and the resume behaviour is A14 and SPK10.

## Problem

Nothing stops an unattended run. `claude -p` keeps going until the work is done
or the account refuses it, and the machine underneath bills either way. A
person watching is the only thing holding both budgets today, and release one
takes that person away.

Crude is the requirement, not a compromise. The experiment asks whether a
ceiling stops a night, not whether it stops one gracefully. A run killed
mid-sentence with its work lost is a pass.

## What is not yet decided

The numbers. The cost ceiling waits on SPK11 to price an hour, and the
allowance ceiling waits on SPK12 to size the week. Building the mechanism needs
neither, so start it against placeholder numbers if the spikes lag.

An assistant wrote the check below. You have not agreed to it.

## Definition of done

- A run that reaches the cost ceiling stops. A run that reaches the allowance
  ceiling stops.
- The account of the night (bar-bwby) records the stop, so the morning tells a
  ceiling apart from a crash without opening the transcript.
- A run that stays under both ceilings finishes untouched.

## Where this comes from

- `docs/product-manager/release-1.md` — the guard table, and build order
  step 4.
- `docs/product-manager/risks-and-spikes.md` — RSK2 and RSK3, and A14 for the
  resume behaviour that is deliberately out of scope.
