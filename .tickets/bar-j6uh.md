---
id: bar-j6uh
status: open
deps: []
links: []
created: 2026-08-16T17:40:55Z
type: task
priority: 2
assignee: Roman Gonzalez
tags: [job-model, backlog]
---
# Reuse the worker, not the orchestrator

## Context

Release one runs one ticket on one machine. `spike-dispatch` therefore creates
one orchestrator droplet per job: it runs that job, pushes the branch and the
account row, and deletes itself. Nothing is reused, and nothing waits for a
second job.

The eventual system runs a backlog. Something has to keep several jobs moving
without a boot between each, and that is what this records, because a first
attempt at it was built on 2026-08-16 and then cut before it ran.

## What the first attempt got wrong

That attempt kept the **orchestrator** warm. It held a queue directory on a
tmpfs, took jobs off it one at a time, and deleted the droplet once the queue
had been empty for an idle timeout. `code-critic` found eight critical defects
in it and six were consequences of the reuse alone:

- Two dispatches starting close together both find no droplet and both create
  one. DigitalOcean allows duplicate names, so one of the two is left billing
  with nobody holding its host key, and nothing can ever adopt or identify it.
- A second job runs `git checkout` in the clone the first job is still using.
  The first job's account row then reports a commit count against a moved HEAD.
- A re-dispatched label finds `refs/heads/spike/<label>` already there and dies
  before it boots a worker, on a machine that then deletes itself carrying the
  only log.
- The flag that says "this droplet has committed to deleting itself" is never
  cleared. One failed delete leaves the droplet running and refusing every
  later job.
- The captures accumulate on the tmpfs — /run is about 200 MB on `s-1vcpu-2gb`
  — until the queue directory itself cannot be written.
- Liveness was a pid file, and `kill -0` answers yes for any recycled pid.

Two further things were already decided against it and had been missed.

**The job model rejected queueing.** `docs/developer/job-model-decisions.md`
says a full pool rejects rather than queues, because queueing brings ordering,
starvation, and a promise about when a job will run that the system cannot
keep. What replaces it there is admission control: check the pool, then check
the window, then `RunAdmitted` or `JobDeferred`.

**The wrong machine was being kept warm.** The same document says a pooled
worker is faster than a cold one because its repositories are cloned against a
shared object store that is kept up to date. The saving is the clone. Keeping
an orchestrator warm saves only a droplet boot, which is about a minute of wall
clock on a machine nobody is watching.

## What this asks for

A pool of **workers**, each holding a warm object store, and admission control
in front of it. One run per worker at a time, which is what the job model
already commits to. The thing that outlives a run is the worker, and the
orchestrator stays per-run or disappears into whatever the control plane
becomes.

Two questions this has to answer that the per-job shape does not:

- What keeps a pooled worker's object store up to date, and what happens to a
  clone whose shared store was pruned underneath it.
- Where admission control runs, given that it must survive the laptop closing
  just as a run must.

## What carries over from the per-job work

Most of it. `scripts/droplet-lib.sh`, the self-delete through the metadata
service, the per-run SSH key registered with DigitalOcean and deleted on the
way out, seeding a repository over SSH, the detached start, the secrets on
stdin, and pushing the branch and the account row into the `barbarosa/`
namespace are all independent of how many jobs a machine takes.

## Where this comes from

- `docs/developer/job-model-decisions.md` — admission control, the pool, and
  the rejection of queueing.
- `docs/product-manager/release-1.md` — why the backlog was cut from release
  one.
- `bar-y282` — SPK13, where the per-job dispatcher was built.
