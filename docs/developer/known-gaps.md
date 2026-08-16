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

## The measurement dies with the droplet

An unattended run answers none of the questions the spike machinery exists to
ask, and reports success while doing it.

`orchestrate_push_account` builds its commit from one file, `account.jsonl`.
That row carries the label, the ending, the exit code, the commit count, the
branch and the worker. It carries no tokens, no `total_cost_usd`, and no window
reading. `spike-run` writes all of those into `runs/<id>/row.json` beside
`result.json`, `stderr.log`, `transcript.jsonl` and `ledger.jsonl`;
`sandbox_pull_capture` brings the lot back to the orchestrator, and
`orchestrate_retire` then deletes the machine holding it.

So every question S1, SPK11 and SPK12 were built to answer — what did this cost,
how much of the window did it burn — is unanswerable for any run that was not
watched. This is the same shape as the lost branch above, one level up: the
deliverable survives and the evidence about it does not.

The fix is small. Build the account commit from the whole of `$OUT_DIR` with a
temporary index rather than from one blob.

## Nothing protects the orchestrator's own droplet

`spike-sandbox` guards its worker with `trap sandbox_on_exit EXIT`.
`spike-orchestrate` has no trap at all. Any exit after it writes its started
marker — a signal, an out-of-memory kill on a 2 GB single-core box, an unguarded
failure — leaves the orchestrator and its worker running, with the dispatch long
gone and *"The laptop is done"* already printed.

The entry above about an operator destroying the machine by hand is the
deliberate case. This is the machine dying on its own, which nothing covers.

`orchestrate_api` makes it worse by not retrying. A dropped connection makes
`curl` report `000` and `orchestrate_retire` dies on it, writing its complaint
to a log on the droplet it just failed to delete.

## A long run loses everything it produced

`SANDBOX_RUN_TIMEOUT` defaults to 7200 seconds. The push credential expires
after 3600. A run that goes past the hour reaches `orchestrate_push_evidence`
holding a dead token, the push fails, `orchestrate_main` swallows it with
`|| true`, and the droplet carrying the branch, the ledger and the log is
deleted anyway.

`--collect` then shows nothing at all, and that run is indistinguishable from one
that was never dispatched. The entry above frames the token's hour as a future
constraint on queueing. It bounds runs today, at half the timeout the wrapper
already permits.

## Key handling on the paths that fail

Three smaller things, all on the failure side where nobody looks.

`--collect` removes every state directory whose droplet is not in the current
listing. A dispatch that has created its key directory but whose `droplet create`
has not yet returned matches that description, so a `--collect` in that window
destroys the host key of a droplet about to exist — producing exactly the
unverifiable machine this design added the state directory to prevent.

The account-wide worker key is registered before the droplet is created, and
every `dispatch_die` after that exits without deleting it or naming it.
`dispatch_report_stale_keys` runs only after a dispatch has succeeded, so the
failures that create the leak are the ones that never report it.

The worker private key stays on the laptop for the life of the droplet, though
nothing reads it after `dispatch_give_worker_key`. The host key has to survive
that long. This one does not.

## A lost branch still reports success

`sandbox_pull_branch` warns and returns 0, so the run's exit status is 0 and
`sandbox_record_ending` has already written `RunFinished`. The only surviving
signal is `commits: null` rather than `0` — the distinction this page has already
called accurate and unread.

The cause of the lost branch is fixed. The shape that made it invisible is not.
An ending of its own would put it in the field a reader actually looks at.

## The suites contain assertions that cannot fail

Naming these individually, because "the tests are weak" is not actionable and
these are.

The `ssh` stub in `dispatch-lib.test.sh` logs to `${STUB_SSH_LOG:-/dev/null}`,
and no case sets `STUB_SSH_LOG`. Its comment claims the arguments are recorded.
They go to `/dev/null`.

The two assertions that look like they check the dispatcher pins its host key
are checking the text of a help message. `dispatch_ssh` is stubbed wholesale, so
nothing in that suite asserts the dispatcher's connection or its git push is
pinned at all. The sandbox suite does assert this for its side; the dispatcher's
pinning has no test.

An `assert_excludes` for a secret runs on a path that dies before any connection
opens, so it passes against a script that does nothing. Two more in
`orchestrate-lib.test.sh` run against a file truncated three lines earlier, and
an empty haystack passes every `assert_excludes` ever written. A `git` stub is
set to print `3` and the case then asserts the value is `3`.

Eight stub knobs in `dispatch-lib.test.sh` are never set by any case, and each
one is a failure path whose message says the droplet is running and billing.

What has no coverage at all: `dispatch_seed_project`, which is stubbed in every
case and is the highest-value missing test, since it runs in the process holding
all three tokens; `orchestrate_main` and `orchestrate_run_job`, which nothing
calls, so the started marker's contract and the working-directory fix have no
regression test; `droplet_pin_host_key`'s empty-key branch, which has six lines
of comment and no assertion; and `droplet_find`'s full-scan `awk`, where a
maintainer simplifying back to `{print; exit}` passes all 24 assertions and
reintroduces the SIGPIPE bug the comment warns about.

## Leftovers from the cut queue

`spike-orchestrate`'s `meta.description` still says it runs queued jobs and
deletes the droplet once the queue stays empty. There is no queue.

Both packages carry runtime inputs nothing calls: `findutils`, `jq`, `openssh`
and `util-linux` in `spike-orchestrate`, `findutils` and `util-linux` in
`spike-dispatch`. `secret_check_line` takes a `name` argument it never uses.
`droplet_await_gone` has one caller, reached only through `--reset`, which the
dispatcher never uses — so the file header's claim that both callers need these
primitives is true of four functions and not of that one.
