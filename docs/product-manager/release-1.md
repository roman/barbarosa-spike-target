# barbarosa — release one

**Status:** decided 2026-08-08 · see [discovery-notes.md](discovery-notes.md)

Release one exists to prove the box holds. Not that the work is good — that
the machine can be left alone overnight without costing money it should not,
burning a week's allowance for nothing, or destroying a repository. Work
quality is deliberately out of scope, and the code produced on the first
night may well be thrown away.

## Target outcome

*I close the lid, sleep, and in the morning nothing catastrophic has
happened — and I can tell whether it did any work.*

Success is partial output. A night that produces half a ticket and stops
cleanly is a win. Failure is any guard breached, or no way to tell the
difference between "produced nothing" and "produced something".

## Why machinery risk before product risk

The obvious first release is the one that answers whether unattended output
is worth reviewing at all, since that assumption underpins everything. But
supervised runs with socrates have already been done several times and the
output was useful. What is untested is the *unsupervised* half, and the
cheapest way to reach it is to trust the machinery first.

This is the ordering Patton takes from the Mona Lisa strategy: when product
risk is already partly retired, go at the technical risk that could blow the
schedule or the budget. The reverse order — proving output quality on a
machine that can delete a repository — puts the unrecoverable failure last.

## The guards

Three ways the night can end catastrophically. They are not equivalent, and
the difference decides the build order.

| Guard | Risk | Failure | Recoverable | Spike |
|-------|------|---------|-------------|-------|
| Blast radius | RSK1 | Repositories gone through push privileges going wrong | **No** | SPK6 |
| Cost | RSK2 | A lot of money spent on VM time | Yes, once | SPK11 |
| Allowance | RSK3 | The weekly quota burned with nothing to show for it | Yes, once | SPK12 |

Cost and allowance are the same problem wearing two hats, and the answer to
both was arrived at during mapping: put the work on hold and resume
automatically when the budget returns, rather than aborting. For release one
a hard ceiling that stops the run dead is sufficient; the resume behaviour
can come later.

Blast radius is different in kind. There is no putting "my repositories are
gone" on hold. It is the only failure on the list that cannot be walked back,
and it is the one that originally motivated answering every permission prompt
by hand.

The mechanism is already decided, in the containment-weakened section of
[the archived register](archive/2026-08-04-risks-and-spikes.md): constrain
the *operation* rather
than the repository. Reads anywhere the operator can read. Writes that cannot
force-push, cannot delete, and land only on branches under a namespace the
job owns. The push credential is delivered the way the subscription token
is — over stdin, into a per-run `ssh-agent`, dying with the run.

Worth restating why that shape and not a pre-declared repository allowlist:
an allowlist makes the worker markedly less capable than the laptop it stands
in for, and the point of the system is that it feels like the same
environment running overnight.

That analysis is explicit that the credential does not inherit A6's audited
property by resembling it — it inherits it by being delivered and audited the
same way, which is a claim to test. It is carried in the live register as A8
and A9, and SPK6 is the spike that settles both. Release one is where that
happens: the first task, not an assumption the rest rests on.

## Build order

1. **Blast radius.** Provisioning keys, scoped. Verified by attempting to
   push somewhere the worker should not reach. Must hold on night one.
2. **Hard ceilings.** Cost cap and token cap that stop the run. Crude is fine.
3. **It ran at all.** Lid closed, VM up, one ticket read, something produced.
4. **Minimal account of the night.** Enough to distinguish no output from
   partial output.

## Above and below the line

| In release one | Deferred |
|----------------|----------|
| Tell an agent "work on the spec" | Presentation of what changed |
| Cloud VM survives the lid closing | How to see the changes |
| Sandbox and scoped keys hold | A demo |
| Read one ticket, ralph loop | Checking outcomes hold true |
| Stop and wait on a human decision | Review and play with the results |
| Stop on budget | **Landing in trancada** |
| A minimal account of what happened | Reiterating on the spec |

Giving up the merge is the significant cut. Release one produces work that
gets looked at and probably discarded, because the question it answers is
whether the box held rather than whether the work was any good. Everything in
the right-hand column is what makes the output *useful*, and none of it
matters if a night can still cost a repository.
