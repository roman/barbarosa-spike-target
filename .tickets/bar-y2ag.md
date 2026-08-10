---
id: bar-y2ag
status: open
deps: []
links: []
created: 2026-08-09T07:45:06Z
type: task
priority: 0
assignee: Roman Gonzalez
parent: bar-m36e
tags: [spike, release-1, rsk1]
---
# SPK6: Prove the scoped push credential holds

## Context

A worker has to push its results somewhere, which means handing an
unsupervised session write access to your repositories.

You settled the shape of that credential on 2026-08-07, in the containment
section of `docs/product-manager/archive/2026-08-04-risks-and-spikes.md`.
Constrain the operation, not the repository: read anywhere you can read, and
write only in ways that cannot force-push, cannot delete, and land on branches
under a namespace the job owns. You rejected an allowlist of repositories
because it makes the worker less capable than the laptop it stands in for.

## Problem

This is the only failure in release one that cannot be walked back. Money can
be paid again and an allowance refills, but a destroyed repository does not
come back. It is why you answer every permission prompt by hand.

Two beliefs hold it shut and nobody has tested either. A8 says a push
credential piped over stdin into a per-run `ssh-agent` stays off argv and disk,
and dies with the run. A9 says the forge enforces the write constraints, not
the session's good manners.

The containment analysis is blunt about this. The credential does not become
safe by resembling A6's token. It becomes safe only if we deliver and audit it
the same way, and that is the claim under test.

## What is not yet decided

Nobody knows whether the forge can enforce A9, or by what mechanism. A deploy
key might do it. A fine-grained token with branch rules might do it. Nobody has
checked which combination refuses a force-push to a branch the key otherwise
owns. If none of them do, A9 is false, and containment needs rethinking rather
than building.

An assistant wrote the check below. You have not agreed to it.

## Definition of done

- Pipe a push credential to a running worker over stdin. `scripts/spike-audit.sh`
  then finds it in no process argv, and in no file under `/home`, `/root`,
  `/tmp`, `/var/tmp` or `/etc` — the same audit that cleared the subscription
  token.
- From inside that worker, try a force-push, a branch delete, and a push
  outside the job's namespace. The forge refuses all three, and you capture the
  refusals rather than describe them.
- Write the answers to A8 and A9 into
  `docs/product-manager/risks-and-spikes.md`. Both then leave the live
  register.

## Where this comes from

- `docs/product-manager/risks-and-spikes.md` — A8 and A9 are the beliefs under
  test, RSK1 is what goes wrong, SPK6 is this work.
- `docs/developer/worker-vm.md` — how the subscription token is delivered and
  audited today. Copy that.
- `docs/product-manager/release-1.md` — build order, step 1.
