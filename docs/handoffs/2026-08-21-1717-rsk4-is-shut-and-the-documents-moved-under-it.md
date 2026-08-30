# RSK4 is shut, and the documents moved underneath it

A job started 22 seconds after this laptop began to suspend, finished, pushed
its branch and its account row to GitHub, and deleted both machines it had used.
The laptop stayed closed for nine hours. That was the last thing SPK13 was
opened to establish, so `bar-y282` is closed and A17 has left the live register.

Two things happened after it. The receiver — the always-on thing that accepts a
request and keeps a backlog moving — got mapped, and it turned out most of it is
already built. Then the documentation was rebuilt around one story: 4,990 lines
across 32 files became 3,261 across 19, and **most documents were renamed or
moved**, which is the part that will bite anyone resuming with old paths in
their head.

Three commits on `master`: `1be0fd7`, `b1a2c1f`, `f0aeef3`.

## What Was Done

### The lid closed, and the run happened without the laptop

I ran the preflight, and the operator ran the dispatch in their own terminal so
they could watch for the line that says the laptop is finished and close the lid
inside the window that follows.

Two things about this machine had to be checked first, and both would have
silently invalidated the test. `HandleLidSwitchExternalPower=ignore` means
closing the lid on AC power does nothing, and `HandleLidSwitchDocked` does the
same with an external monitor attached. The operator was on battery at 55%
with no monitor connected, so the run was safe to attempt — but a plugged-in
laptop would have produced a run that looked like a pass and proved nothing.

Run `spk13-10`, orchestrator `593173806` and worker `593174142`:

```
04:06:11  the lid closes                              systemd-logind
04:06:13  the laptop begins to suspend                systemd-sleep
04:06:35  the job starts                              account started_at
04:08:07  the job ends, exit code 0                   account ended_at
04:08:26  both droplets are gone                      DigitalOcean
13:27:46  the lid opens                               systemd-logind
```

Four clocks carry that timeline and only one is this laptop's. DigitalOcean's
action log was the useful find — it records droplet create and destroy times
independently of anything we wrote, and it is how I established that both
machines deleted themselves while the laptop slept.

Two details I recorded rather than smoothed over. The worker droplet was created
two seconds *before* the lid closed, which does not weaken the result — the
ticket asks for the job's start time to fall after the lid, deliberately,
because a worker already survives a closed connection under `setsid`. And the
operator had about 50 seconds between the dispatch returning and the run
starting, and used 26. That margin is small and it shrinks if anything ever
keeps a worker warm.

### The receiver was mapped, and most of it is already built

The operator asked to move toward an MCP server that receives a request and
works a backlog. I ran a mapping session rather than designing, and the story
they told was much larger than the ask: finish a spec, hand over a committed
backlog, go offline, and come back to work that was delegated across workers,
with the project notes updated and a demo waiting.

Reading `~/Projects/self/socrates` collapsed it. The ralph loop already triages
a role each iteration, computes the unblocked frontier with
`spec ready -a ralph`, reconciles task states as a PM by reading the handoff
each session leaves, and escalates to `.msgs/` instead of guessing. The
receiver does not have to invent delegation; it has to move a working loop onto
a machine that is not the laptop. Two gaps remain: ralph runs one session at a
time, and its controls are files in the working tree of whichever machine runs
it.

I got two things wrong in that session and the operator corrected both. I
offered "run ralph against barbarosa from this laptop" as the cheap first slice;
running it on the laptop means running it in the Lima sandbox, and standing that
sandbox up is exactly the per-project cost the work exists to remove. And I
priced splitting the spec repository from the work repository as roughly double
the first slice. The operator pushed back — it is two parameters that currently
hold the same value — and they were right about the interface. The cost sits in
four behaviours behind it, none of which fires while both parameters match.

Decided: the MCP server comes first, and on a block the ticket and its
dependents stop while independent work carries on. Findings are `DVRY5`
through `DVRY8` in
[`discovery-notes.md`](../product-manager/discovery-notes.md).

### The documentation lost a third of itself

The operator asked for an information-architecture pass with a heartless eye.
Four structural problems came out of it.

**Three front doors, on three dates, one contradicting a live decision.**
`vision.md` still described the MVP as SSH to one hard-coded VM, and `brief.md`
told the reader a job with no allowance waits in a queue — which
`job-model.md` had since rejected outright. They became one `README.md` at the
repository root, where someone cloning this actually lands. There had been no
root README at all.

**Three documents written as lab notebooks.** `usage-oracle.md`,
`s1-burn-and-ceiling.md` and `spk13-do-worker-boot-proof.md` were organised by
session, so later sections corrected earlier ones and a reader had to finish
the file to learn what was true. Each now opens with the answer and keeps the
evidence beneath it. Those three went 413 → 174, 397 → 174 and 866 → 388.

**Status lines that lied.** Four of thirteen asserted something false —
`worker-vm.md` claimed it was unproven against a real run. They now appear only
on registers and records, where the state is the content.

**The job model had three homes and no front door.** The event glossary, the
board and the reasoning sat at three levels in two markup languages, each
pointing at one of the others, and nothing pointed at the glossary. The glossary
moved beside the reasoning and the reasoning now names all three parts.

The renames, since old paths are the thing most likely to trip the next session:

| Was | Is |
|---|---|
| `docs/vision.md`, `docs/brief.md` | `README.md` (repository root) |
| `docs/developer/worker-vm.md` | `docs/developer/worker.md` |
| `docs/developer/usage-oracle.md` | `docs/developer/allowance.md` |
| `docs/developer/account-of-a-run.md` | `docs/developer/run-account.md` |
| `docs/developer/job-model-decisions.md` | `docs/developer/job-model.md` |
| `docs/timeline-1-events.org` | `docs/developer/job-model-events.org` |
| `docs/reference/spike-run.md` | `docs/developer/spike-run.md` |
| `docs/spikes/s1-burn-and-ceiling.md` | `docs/spikes/spk01-burn-and-ceiling.md` |
| `docs/spikes/spk6-push-credential.md` | `docs/spikes/spk06-push-credential.md` |
| `docs/spikes/spk13-do-worker-boot-proof.md` | `docs/spikes/spk13-unattended-run.md` |
| `docs/reference/inventory.md` | deleted — nothing generated it |

`docs/README.md` now carries the rules that produced all of this: filing by
role, four kinds of document and how each ages, and the naming rule. Spike
records are `spk<NN>-<what-it-settled>` so the directory sorts in spike order.
`docs/spikes/tasks/` was deliberately left alone — each filename stem is the run
label in a committed ledger row, so renaming one breaks the trace from a
measurement back to the text that produced it.

## What's Next

- **Cost and allowance ceilings** — `bar-2sb5`, then `bar-qadv`. Build order
  step 4, and the last thing before `bar-srbh`.
- **A socrates spec for the MCP server.** The shape is decided; the spec is not
  written.
- **`spikes/s1/weekly.jsonl` has no row since 2026-08-10.** `bar-zt6t` only
  advances when rows get appended at session boundaries.
- **Re-render `docs/diagrams/timeline-1-events.svg` and `.png`.**

## Gaps

- The diagram's `.puml` source now names `docs/developer/job-model.md`; the
  rendered `.svg` and `.png` still carry the old filename. Plantuml fails on the
  `EventStorming.iuml` include from a bare invocation, so I restored both
  rendered files untouched rather than commit a broken render.
- `docs/developer/spike-run.md` was left at 459 lines on purpose. It is a
  field-by-field reference and that shape is right.
- Everything else unfinished is in `docs/developer/known-gaps.md`, unchanged
  this session.

## Skills and meta

### Skills used

- `product-manager:discovery-interview` — mapped the receiver journey — produced
  the backbone, the return path, and `DVRY5`–`DVRY8`.
- `writing:author` — the root README and the discovery findings.
- `writing:handoff` — this.

### Steering

- **The operator could not read my status report at all.** My first reply
  answered "what is next" with ticket identifiers and no plain-language
  description. They said: *"I don't understand the purpose of each task and it
  is hard to assess value, every time you provide a ticket identifier, assume I
  don't know what you mean with that, I cannot relate these names to ideas."*
  This is `wording/detail-dump` and it is the most expensive steer of the
  session, because it landed on the very first thing I said.
  Rule: name the work in plain words first; a ticket id is a trailing reference,
  never the subject of a sentence.
- **I described a local option as cheap without reading what it costs.** I
  offered "run ralph from this laptop" as needing no server. The operator:
  *"(a) I can run it in my laptop, but in a VM, the reason why we are doing this
  is because I don't want it to be in a VM. There was a setup for the project to
  be able to start a VM that would allow safety, that's work per repo."* Rule:
  before pricing an option, read the containment it depends on.
- **I priced an interface as if it were the behaviour behind it.** I put the
  spec-repo/work-repo split at roughly double the first slice. The operator:
  *"why is the seperate spec repo work repo functionality extra challenging? For
  me it is simply two input parameters."* They were right; the cost is in four
  behaviours, none of which fires while the parameters match. Rule: price the
  interface and the behaviour separately, and take the cheap interface early.
- **My cut proposals were too conservative twice.** The operator answered with
  *"Be heartless with deleting stuff that may be noise. Remember we also have
  git and we can come back and look at what it was."* Rule: in a repository with
  history, propose the aggressive cut as the default and let them soften it.
- **`AskUserQuestion` options were rejected in favour of a third framing** —
  the same pattern the previous handoff recorded. The options were not wrong so
  much as too narrow, and the operator's reframing carried information none of
  them did.

### Meta

- **A document set can argue with itself, and nobody notices.** Four documents
  here were written by appending a section per session, so later sections
  corrected earlier ones in place. Every one of them was accurate and every one
  cost a reader the whole file to extract what was currently true. The tell is a
  sentence like "I first wrote that up as X, and a later run showed that was
  wrong." Handoffs are allowed to read that way; documents describing today are
  not.
- **I called six links wrong before checking whether they were.** They pointed
  at the archived register, which is where the old assumptions genuinely live —
  only the link *text* misled. I caught it before asserting it to the operator,
  but only just. Check whether the target is wrong before calling a link wrong.
- **Chasing a render was a side quest that damaged a committed artifact.** I
  tried three times to re-render the events diagram, and one failed run
  overwrote `timeline-1-events.svg` with an error image before I restored it
  from `HEAD`. When a pipeline is not the task, restore and flag rather than
  keep trying.
- **The Edit tool raced a linter twice**, failing with "File has been modified
  since read" on a file nothing else was touching, which cost a re-read each
  time. Writing through `bash` heredocs and small perl scripts avoided it for
  the rest of the session. Recurring friction, `edit-tool-linter-race`.
- **`python3` is not on PATH in this devenv**, though `perl` and `jq` are. Two
  edit scripts had to be rewritten after the first failed.
