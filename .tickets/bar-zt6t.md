---
id: bar-zt6t
status: in_progress
deps: []
links: []
created: 2026-08-09T07:45:06Z
type: task
priority: 1
assignee: Roman Gonzalez
parent: bar-m36e
tags: [spike, release-1, rsk3]
---
# SPK12: Size the weekly allowance window

## Context

The Max subscription has two limits, one over five hours and one over seven
days. The calibration runs sized the five-hour window, because a single job
moves it enough to see.

The seven-day window is the one this account actually hits, and it is still
unsized. No single job moves it further than its own measurement error, so
running another experiment will not size it either.

## Problem

Without a size, any ceiling set against the week is a guess. A run can pass
every five-hour check and still exhaust the week, and an exhausted week locks
the account for days. You recover from that exactly once, by waiting.

## What is not yet decided

How many rows over how many days is enough to state a number, and with what
error. Nobody has set a stopping rule, so nothing currently ends this spike.

An assistant wrote the check below. You have not agreed to it, and it is the
part most likely to be wrong, because it assumes differencing rows is a good
enough method.

## How it runs

Append a row at every session boundary:

    nix run .#spike-weekly -- --out spikes/s1/weekly.jsonl

Rows land in `spikes/s1/weekly.jsonl`, which is committed, and the answer comes
from differencing them over time. The last row is dated 2026-08-04, so the
series has a gap.

The usage endpoint rate-limits its own reading. That is why this polls at
session boundaries rather than on a timer.

This spike needs days to pass rather than work to be done. It costs nothing to
leave open, and starting it again will not hurry it.

## Definition of done

- `spikes/s1/weekly.jsonl` covers enough distinct days to state a weekly
  allowance size with an error bar.
- A16 has that number in `docs/product-manager/risks-and-spikes.md`, and leaves
  the live register.

## Where this comes from

- `docs/product-manager/risks-and-spikes.md` — A16 is the belief under test,
  RSK3 is what goes wrong, SPK12 is this work.
- `docs/spikes/spk01-burn-and-ceiling.md` — the calibration that sized the
  five-hour window and could not size this one.

## Notes

**2026-08-09T07:45:39Z**

Already open. Last row in spikes/s1/weekly.jsonl is dated 2026-08-04; the series has a gap since then.

**2026-08-10T01:12:34Z**

Row appended, closing the gap since 2026-08-04. It also shows differencing is not enough on its own: seven_day fell 52% to 18% while cost_usd_total stayed at $20.641 and the ledger stayed at 18 rows. Nothing was spent in six days, so the window decayed as old usage aged out of the rolling seven days. A pair of rows with no spend between them yields a negative dollars-per-point slope, which is meaningless. Only pairs that straddle ledger activity carry signal, and a stopping rule has to say so. The How-it-runs command was also missing --out; corrected.
