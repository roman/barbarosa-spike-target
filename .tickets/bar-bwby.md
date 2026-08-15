---
id: bar-bwby
status: closed
deps: []
links: []
created: 2026-08-09T07:45:07Z
type: feature
priority: 0
assignee: Roman Gonzalez
parent: bar-m36e
tags: [release-1]
---
# A minimal account of a run

## Context

Release one asks whether the machine can be left to run unattended without
doing damage. Answering that afterwards needs a record of what happened while
nobody was watching.

This started life as the last step of the build order, on the reading that its
job is to present the run's work. It is now the second step, because that
reading was wrong.

## Problem

Without a record, a run that never started looks exactly like a run that
happened and was stopped safely. Both leave no damage, no bill and no work.
The experiment then reports a pass it never earned.

That makes the account the instrument, not the summary. Every other step in
release one is read through it: whether a guard stopped a run, whether a run
happened at all, whether the dispatcher outlived the lid.

The harness has to write it, not the session. The session is the party under
review, and the wrapper already counts commits rather than trusting the fetch
for that reason (`docs/developer/worker-vm.md`). Everything release one needs
is something the harness knows without asking the session: when the job
started, why it stopped, how many commits came back.

A11 — whether a ticket's stated outcomes are checkable from outside the
session — is a different and harder question. It belongs to SPK8 and is not
needed here.

## Definition of done

- After a run, one artifact says when the job started, why it stopped, and
  whether it left commits.
- Every field is written by the harness. Nothing in it is taken from the
  session's own account of itself.
- The artifact exists for a run that failed and for a run that produced
  nothing. An account that only appears on success cannot distinguish the two
  cases it exists to distinguish.
- Reading it does not require opening the transcript.

Presentation of what changed, how to browse a diff, and a demo are all below
the line for release one. Minimal is the requirement, not a compromise.

## Where this comes from

- `docs/product-manager/release-1.md` — target outcome, and build order
  step 2.

## Notes

**2026-08-10T01:57:58Z**

Built. spike-account.sh writes account.jsonl beside the ledger; spike-sandbox arms it from an EXIT trap so a run that never started still leaves a row. Endings: RunFinished, RunCrashed, RunNeverStarted, WrapperStoppedWatching. The last two are not on the events board and are recorded as owed a sticky in job-model-decisions.md. CapacityCeilingReached is not available to the account: the host sees an exit code, not a reason, so a ceiling and a crash both arrive as RunCrashed with the code kept verbatim. Reasoning is in docs/developer/account-of-a-run.md. Two known holes, both documented: SIGKILL cannot be trapped (--attach closes it), and --attach trusts whatever marker is on the worker, so attaching with no run in flight reports the previous one.

**2026-08-15T22:10:37Z**

The account was written by the harness for a run on a DigitalOcean droplet on
2026-08-15, which is the first time it has recorded anything outside Lima. The
row carried the label, the worker as digitalocean:143.198.139.74, the branch,
a start time from the host clock, an end time, ending RunCrashed, exit code 1
and a commit count of zero.

That run failed for a reason of its own -- Claude Code refuses
bypassPermissions as root -- and the account recorded the failure correctly
rather than being confused by it, which is the property this ticket exists to
get. The row also distinguished "the session committed nothing" from "the
branch never came back", since the fetch succeeded and the count was taken
rather than assumed.

Still open, and the reason this stays in progress: no run has happened with
nobody watching. The start time here falls while the laptop was awake and
driving the wrapper, so it does not answer the question the account is the
instrument for.

**2026-08-15T23:21:18Z**

Closing this against its own definition of done, each condition now having a
run behind it rather than a test.

One artifact says when the job started, why it stopped and whether it left
commits: account.jsonl carries started_at, ending, exit_code and commits.
Every field is the harness's -- the start time comes from the host clock and
the commit count from rev-list, neither from the session's account of itself.
The artifact exists for a run that failed and for one that produced nothing:
spk13-01 recorded RunCrashed with exit code 1 and zero commits when the session
was refused, and spk13-02 recorded RunFinished with one, from the same wrapper
against the same task. Reading either takes one line of JSON and no transcript.

An earlier note here said this stayed open until a run happened with nobody
watching. That was wrong about which ticket owns it: an unattended run is what
bar-y282 and bar-srbh exist to produce, and this ticket only ever had to make
the record that would make such a run readable. The record works, and it worked
first on the run that failed.
