# barbarosa — release one

**Status:** decided 2026-08-08 · build order amended 2026-08-09 · see
[discovery-notes.md](discovery-notes.md)

Release one exists to prove the box holds. Not that the work is good — that
the machine can be left to run unattended without costing money it should
not, burning a week's allowance for nothing, or destroying a repository. Work
quality is deliberately out of scope, and the code produced by the first run
may well be thrown away.

## It is an experiment, not a solution

Patton separates two things that both get called an MVP. A *minimum viable
solution* is the smallest release that achieves an outcome for a real user.
An *MVPe* — minimum viable product experiment — is the smallest thing you
can build to prove or disprove an assumption.

This is the second kind, and saying so changes the success test. A run
where the scoped credential refuses a force-push, the ceiling stops it,
and nothing useful gets written is a **pass**: the box held, which is what
was being asked. Read as a release, the same run looks like a failure.

The one thing that cannot be missing is the record. "Nothing useful was
written" is a result. "Nothing is here" is not.

The name stays "release one" because it is the first thing that ships. What
it ships is knowledge.

## Target outcome

*I close the lid, sleep, and when I come back nothing catastrophic has
happened — and I can tell whether it did any work.*

Success is partial output. A run that produces half a ticket and stops
cleanly is a win.

Three conditions make a run a pass. An account of the run exists, written
by the harness. Its start falls after the lid closed. No guard was breached.

The first carries the other two. Without the account, "no guard breached" is
not evidence of anything, because a run that never started breaches nothing
either. A guard that was never tested did not hold — it was never asked.

Everything not needed for that outcome is cut, and two things were cut
late: working several tickets in a loop, and spreading them over several
machines. Both are what makes the system *useful*, and neither is needed to
find out whether it is *safe*. One ticket on one machine answers the
question.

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

Three ways a run can end catastrophically. They are not equivalent, and
the difference decides the build order.

| Guard | Risk | Failure | Recoverable | Spike |
|-------|------|---------|-------------|-------|
| Blast radius | RSK1 | Repositories gone through push privileges going wrong | **No** | SPK6 |
| Cost | RSK2 | A lot of money spent on VM time | Yes, once | SPK11 |
| Allowance | RSK3 | The weekly quota burned with nothing to show for it | Yes, once | SPK12 |
| Dispatch survives | RSK4 | Nothing ran, because the dispatcher stopped with the laptop | Yes, but the run is gone | SPK13 |

Cost and allowance are the same problem wearing two hats, and the answer to
both was arrived at during mapping: put the work on hold and resume
automatically when the budget returns, rather than aborting. For release one
a hard ceiling that stops the run dead is sufficient; the resume behaviour
can come later.

RSK4 is the odd one out. It breaches no guard and costs nothing — the machine
afterwards simply looks the way it did before. It is on the list because the
target outcome opens with closing the lid, and every document so far names a
control plane without saying where it runs. If it runs on the laptop, the
release cannot be run at all, let alone passed.

It is also the only guard on the list that cannot be watched directly. The
other three announce themselves — a bill, a spent allowance, a repository
gone. This one is caught by the account of the run carrying a job that
started after the lid closed, or by there being no such job.

That is how it was caught. Run `spk13-10` on 2026-08-18 started 22 seconds
after the laptop began to suspend and finished while the lid stayed shut, which
closes RSK4 and SPK13; the evidence is in
[spk13-do-worker-boot-proof.md](../spikes/spk13-do-worker-boot-proof.md).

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
environment running unattended.

That analysis is explicit that the credential does not inherit A6's audited
property by resembling it — it inherits it by being delivered and audited the
same way, which is a claim to test. It is carried in the live register as A8
and A9, and SPK6 is the spike that settles both. Release one is where that
happens: the first task, not an assumption the rest rests on.

## Build order

1. **Blast radius.** Provisioning keys, scoped. Verified by attempting to
   push somewhere the worker should not reach. Must hold on the first run.
2. **A minimal account of a run.** When a job started, why it stopped,
   whether it left commits. Enough to distinguish no output from partial
   output, and no more.
3. **Somewhere to dispatch from.** A home for the dispatcher that is not the
   laptop. Cheap, needs no credential. Proved by an account whose start time
   falls after the lid closed.
4. **Hard ceilings.** Cost cap and token cap that stop the run. Crude is fine.
5. **It ran at all.** Lid closed, VM up, one ticket read, something produced.

The account was written as the closing step, on the reading that its job is to
present the run's work. That is the wrong job for it in an experiment. It is
the instrument the other four steps are read with, and nothing below it can be
assessed without it — least of all the step that asks whether a run happened.

The harness has to write it, for the same reason the wrapper counts commits
rather than trusting the fetch: the session is the party under review. A11 asks
whether a ticket's stated outcomes are checkable from outside the session that
produced the work, and release one does not need that answered. It needs when
the job started, why it stopped, and how many commits came back — three things
the harness already knows without asking the session anything.

## Above and below the line

| In release one | Deferred |
|----------------|----------|
| Ask a Claude session to work a spec; it calls barbarosa once | **Working a backlog in a loop** |
| A dispatcher that is not the laptop | **Spreading work over several machines** |
| Cloud VM survives the lid closing | Presentation of what changed |
| Sandbox and scoped keys hold | How to see the changes |
| Read one ticket and run it | A demo |
| Stop and wait on a human decision | Checking outcomes hold true |
| Stop on budget | Review and play with the results |
| A minimal account of what happened | **Landing in trancada** |
| | Reiterating on the spec |

Giving up the merge is the significant cut. Release one produces work that
gets looked at and probably discarded, because the question it answers is
whether the box held rather than whether the work was any good. Everything in
the right-hand column is what makes the output *useful*, and none of it
matters if a run can still cost a repository.

The loop and the second machine are the late cuts, and they are cuts rather
than omissions — both are wanted, and neither is needed to learn whether a
run is safe. The dispatcher for release one is deliberately mechanical: it
reads one ticket, dispatches it, and stops. Judgment about which ticket comes
first, or what to do with a run that stopped for a human, is what gets added
to a loop later. Building it now would put a variable inside the experiment.
