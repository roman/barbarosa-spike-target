---
id: bar-y2ag
status: closed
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

## Notes

**2026-08-10T02:51:29Z**

Credential decision changed from an SSH deploy key to a GitHub App installation token, on the operator's call: the endgoal credential is the App, and A8 being written around an ssh-agent first is not a reason to test the wrong thing. The move costs less than it looks. An App token is a single-line string, so the existing stdin delivery in sandbox-lib.sh and spike-audit.sh both carry it unchanged, where a deploy key would have needed an ssh-agent and a multi-line audit. It also makes A8 stronger: the token expires in an hour, so 'dies with the run' stops being a property we maintain. A8 needs rewording away from ssh-agent before it is tested. Built so far: scripts/spike-push-token.sh mints a repo-scoped, permission-scoped token; 35 offline tests including proof the app JWT reaches curl on stdin and never argv. Registration runbook in docs/developer/push-credential.md. Not yet done: no app registered (manual, operator only), no delivery into a worker, no ruleset, A9 untouched.

**2026-08-10T03:17:53Z**

A9 is answered and holds. Two rulesets on roman/barbarosa-spike-target refused all six violation attempts made with the app token: force-push and delete of a job branch, creation of a branch outside the namespace, and fast-forward, forced and delete pushes to main. Both controls passed, so a worker can still do its job. Refusals captured verbatim in docs/spikes/spk6-push-credential.md. Every attempt used the app token, never the operator's credentials, because an operator who can bypass a ruleset produces a false pass. One condition the original A9 wording hid: a ruleset is configuration on a target repository, so the constraint does not travel with the credential. Every repository a worker can push to needs its own, and one without a ruleset gives a contents:write token the full range. Recorded against RSK1. A8 remains: scope and expiry are confirmed against GitHub (one repository, one hour), but the off-argv and off-disk claim inside a worker is untested because nothing yet delivers a token into one. A dated archive snapshot for A9 is left as the operator's call.

**2026-08-10T04:14:39Z**

A8 answered and holds. One real run (label spk6-01, 80s, exit 0, one commit) delivered both secrets on the launch's stdin. spike-audit ran inside the guest against each while claude was live: argv_hits 0 and disk_hits 0 for both, environ_hits 2, which is the delivery channel A6 already recorded as accepted. The audit alone would have left a gap, because that task never pushed and git writing a credential during a push would have gone unseen. Tested separately on the host with the same helper: clone, commit, real push to the spike target, then search the tree for the token. Zero hits; .git/config holds the helper text and the variable name, not its value. Evidence in docs/spikes/spk6-push-credential.md. A8 and A9 have both left the live register and SPK6 has left the spike table; RSK1 is settled and now carries a standing requirement rather than an assumption: every target repository needs its own ruleset.
