# What is not solid

**Status:** opened 2026-08-16, after the dispatcher moved off the laptop

This is a standing list of what is weak in the spike machinery, kept so the same
debts are not rediscovered by paying for them twice. It is not a backlog —
several entries here are deliberate and will stay. What each one needs is a
reader who knows it is there before they trust the thing it undermines.

Entries leave when they stop being true, not when someone stops worrying about
them.

## The tests cannot see the thing that keeps breaking

Every suite stubs `ssh` and `doctl`. None of them builds a machine. The whole
surface where two computers talk to each other — which is now most of what the
system is — has no automated coverage at all.

This is not a hypothetical. Four defects reached real DigitalOcean droplets on
2026-08-16 while 238 assertions passed, and all four lived in that gap:

- `spike-orchestrate` inherited `lima` and `qemu` from `spike-sandbox`, which
  `nix/lib/lima.nix` overrides, so a droplet built both from source before it
  could start a job.
- The detached orchestrator read its secrets from stdin. A background job in a
  non-interactive shell has stdin redirected from `/dev/null`, so it read EOF,
  and a `read` that fails under `errexit` exits without printing anything.
- `spike-sandbox` takes its repository from `git rev-parse --show-toplevel`, and
  the orchestrator's runner started in the account's home.
- `sandbox_pull_branch` locks on a file under a state directory that only the
  Lima path ever created.

The fourth is the one to remember. Run `spk13-08` recorded `RunFinished` with
exit code 0 while the session's branch stayed on a worker that was then
destroyed. The account said `commits: null`, which the row means as "the branch
never came back" — accurate, and read by nobody.

`nix/packages/worker-host-key-test.nix` is the only test in this repository that
boots anything, and it covers one systemd unit. Closing this properly means
something that stands up two machines and drives a run between them. That is the
largest piece of work on this page and the one I would fund first.

## Nothing bounds how long a droplet can live

Cost safety rests on two things: every droplet carries a tag, and the
orchestrator deletes itself when its job ends. Neither is a deadline.

An orchestrator whose loop wedges keeps its droplet, and its worker, until a
person notices. `spike-sandbox` bounds its own waiting at `SANDBOX_RUN_TIMEOUT`,
two hours by default, which bounds the common case and not the others. There is
no ceiling on the machine itself.

`spike-dispatch --collect` reports droplets under both tags rather than
destroying them, because one of them may be a run still going. That is the right
call for a command an operator runs by hand, and it is not a guard.

The cheapest fix is a deadline the droplet enforces on itself — a systemd timer
in the worker image that deletes the machine after N hours whatever else is
happening. It costs a new image and a repeat of the boot proof, which is the
same price as every other image change.

## An orchestrator killed by hand orphans its worker

The orchestrator destroys the worker it created. Destroy the orchestrator
instead — which is what every error message on this path tells an operator to do
— and the worker is left running with nothing watching it.

The failure messages say to run `doctl compute droplet delete <id> --force`, and
that is still the right advice when a droplet is billing. It is worth knowing
that following it can leave a second machine behind. `--collect` lists both tags
for exactly this reason.

## It is two thousand lines of bash

`scripts/*.sh` plus `nix/packages/spike-sandbox/sandbox-lib.sh` is about 2,200
lines of library code against 4,500 lines of test. The operator has said plainly
that a change this size in bash is not reviewable by reading it, and that is a
fair description rather than a complaint.

Bash was the right choice for spikes that had to be written and thrown away. It
is a worse choice for something that now holds three credentials, creates
billable machines, and runs unattended. Nothing here argues for a rewrite today.
It argues for noticing when the next feature would be the third or fourth thing
this code does, and for treating a rewrite in a language with types and real
error values as a normal cost rather than a defeat.

## The suites run by hand

Eleven `*.test.sh` files exist. The flake wires up exactly one check,
`worker-host-key`, and it is a NixOS VM test rather than a shell suite. The
pre-commit hooks run `shellcheck`, `deadnix` and `nixfmt` — nothing runs an
assertion.

So the 242 passing assertions are 242 assertions that passed when somebody
remembered. This is the repository's existing habit rather than something the
dispatcher introduced, which makes it easier to leave alone and no more correct.

## A test suite once measured the wrong shell

Worth recording because it was invisible and it hid a real defect.
`dispatch-lib.test.sh` captured each case as `out="$(run_dispatch …)" || true`.
Bash disables `errexit` for the whole command in that position, including inside
the command substitution, and the subshell's own `set -e` does not bring it
back. The shipped script runs under `errexit`, because `writeShellApplication`
sets it. The suite was therefore exercising a shell nobody runs, and it passed an
assertion on a message the real binary never printed.

The suite now asserts its own premise: a case runs with `errexit` live and fails
if that stops being true. Any suite in this repository written the same way has
the same problem.

## The push credential lives one hour

`spike-push-token` mints a GitHub App installation token that expires in an hour,
and that expiry is a feature — A8 asks that the credential die with the run, and
a clock is more reliable than anyone's care.

It also constrains what can be built on top. A job dispatched now and run now is
comfortably inside the hour. Anything that makes a job wait — a queue, a pool
with nothing free, a retry after a rate window closes — hands a run a credential
that has already expired. The obvious repair is minting on the machine that runs
the job, and that means the app's private key travels to a droplet, which is a
worse trade than the one it fixes.

This is a real constraint on the backlog work in `bar-j6uh`, and it should be
designed for rather than discovered.

## Every dispatch pays for a build on the droplet

Between the orchestrator answering and the job starting, `spike-dispatch` pushes
the repository, builds `spike-orchestrate` there, and starts it. On run
`spk13-09` that span was 97 seconds: 19:28:54 to 19:30:31. Most of it is
substituting a 426 MiB closure and building three shell packages on one core.

The work happens in the dispatch's foreground on purpose, because a build behind
the last connection that can report anything fails silently. The cost is real
and the placement is right.

Baking `spike-orchestrate` into the worker image removes it. That costs a new
image, an upload, an import and a repeat of the boot proof — about ten minutes
of machine time and a run to confirm it.

## What has not been reviewed

`code-critic` reviewed the queue design that was cut on 2026-08-16. Roughly half
of what is on disk now is newer than that pass: the queue is gone, the launch
path was rewritten twice, and four fixes went in after real runs. A second pass
is running and its findings belong on this page when they land.
