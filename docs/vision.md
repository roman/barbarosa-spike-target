# barbarosa — Vision & Definition of Done

**Status:** draft · pre-code · 2026-07-22

## What barbarosa is

barbarosa is a control-plane MCP server that hands coding tasks to a pool
of unsupervised `claude -p` sessions running on disposable NixOS droplets,
and returns each result as a git push plus the token usage the session
spent. I assign a task (or delegate a ticket) through an MCP tool, the
control plane picks a free VM, injects the Claude Max-subscription token
(one shared rate-limit window, the constraint that shapes everything below)
over an encrypted channel, launches a detached headless session, and later
hands me back a
branch URL and a usage record. Fewer than ten workers, a handful running
at once.

## Why it exists

The primary goal is learning; utility is secondary. barbarosa is a vehicle
for four things I want to understand by building them:

- Orchestrating unsupervised agents as an async job system rather than an
  interactive chat.
- Provisioning disposable machines with Nix, so any worker can be destroyed
  and recreated at will.
- Treating credentials as short-lived secrets injected at runtime that never
  rest on the worker.
- Budgeting work against a shared rate limit rather than a money meter.

The useful outcome is a system that runs my tickets while I sleep. I am
building it by hand instead of using an existing agent runner because I want
to understand it in depth.

## Definition of done (MVP)

The MVP is a **walking skeleton**: the thinnest slice that proves the whole
path end to end. It is done when I can, from a Claude session talking to
the barbarosa MCP server:

1. Call one tool with a task and a target repo.
2. Get back a `job_id` immediately, without blocking.
3. Have the control plane SSH to **one** hard-coded VM, inject the Max
   token over stdin, and launch `claude -p --output-format json` detached,
   intended to survive disconnect (the behavior spike S4 proves).
4. Poll the job and, once done, receive a result that carries the pushed
   branch, the `session_id`, and the token usage the run consumed.
5. Get a failed run back as a failure: a session error, crash, or empty push
   returns its error and whatever usage it spent, not a silent hang.

That is the entire MVP. If the task pushes a branch I can open as a PR and
the usage number is real, it is done.

## Explicitly not in the MVP

I am deferring these on purpose:

- The VM pool and scheduler. One hard-coded worker proves the path.
- The rate-limit governor: the MVP records usage but does not yet gate on
  it. This is the highest-value second increment.
- Resume, fork, and analytics — session lineage comes after the skeleton
  walks.
- Any web UI, auth, or multi-user anything. Single-user by design.

## Dogfooding is the validation strategy

barbarosa has a chicken-and-egg problem: I cannot validate its assumptions
about token burn, rate limits, or session behavior without real Claude
usage, and I have no such corpus lying around. Synthetic tasks would give
weak signal.

The resolution is that barbarosa's own construction is the workload.
The tasks I delegate to the pool are barbarosa development tasks. The
sessions those produce generate the transcripts, the token-burn curves, and
the rate-limit hits that barbarosa exists to measure. The tool is its own
first test subject, and every increment produces the data that sizes the
next one. Before any orchestration exists, I run the same `claude -p` tasks
by hand and keep the JSON usage. That manual phase is already dogfooding, and
its output is spike data.

## One token, one rate limit

Every worker authenticates with the same Max-subscription token, so they
share one rolling rate-limit window. Parallelism is bounded by that window,
no matter how many droplets I run. That is why the governor outranks the
pool, and why the MVP measures usage from day one even before it acts on it.
The details are in [risks-and-spikes.md](product-manager/archive/2026-08-04-risks-and-spikes.md).
