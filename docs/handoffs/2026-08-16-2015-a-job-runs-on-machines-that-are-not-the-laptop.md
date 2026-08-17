# A job runs on machines that are not the laptop

`spike-dispatch` hands a job to a droplet and returns in about two minutes. That
droplet creates a worker, runs the session, pushes the branch and the account to
GitHub, and deletes both machines. Ten commits on `master`, five dispatches,
seven droplets, all destroyed.

`bar-y282` has one thing left on it and it is not code. A17 asked where the
dispatcher lives, and it lives on a droplet now. RSK4 wants a run whose start
time falls after the lid physically closed, and only an operator closing a laptop
can produce that.

## What Was Done

### The dispatcher moved, and the laptop stopped mattering

`spike-dispatch` runs here. It creates an orchestrator droplet, pushes the
repository to it, builds `spike-orchestrate` there in the foreground, starts it
detached, and waits until that process writes a marker saying it began. Then it
returns. `spike-orchestrate` runs on the droplet: it drives `spike-sandbox` once,
which creates the worker and destroys it, then pushes the branch to
`barbarosa/work/<label>` and the run's capture to `barbarosa/account/<label>`,
deletes the ssh key it was given, and deletes its own droplet through the
DigitalOcean API.

Run `spk13-09` is the evidence. The dispatch returned at 19:30:31Z and the
account's `started_at` is 19:31:22Z — stamped by the orchestrator, on a worker
this laptop never touched, 51 seconds after it had finished. `RunFinished`, exit
code 0, one commit, and that commit is on GitHub. The file it wrote carries the
worker's own clock at 19:32:38Z, which sits between the account's start and end
and is the only cross-check available that the row describes the run it claims
to.

I spiked the load-bearing assumption first, because the whole shape depends on
it: a droplet can delete itself. It reads its own id from the metadata service
over HTTP — `/run/do-metadata/v1.json` holds the same answer and is root-only,
correctly, since it also carries the machine's host key — and
`DELETE /v2/droplets/<id>` answers 204 with the connection alive long enough to
print it. Four seconds later it is gone.

### The queue was built, then cut

My first version kept an orchestrator warm between jobs, with a queue on a tmpfs
and an idle timer. The operator had asked for that shape, on the reasonable
ground that a droplet per job sounded like overhead.

`code-critic` found eight criticals and six were consequences of the reuse
alone. The operator then asked the question that settled it: would the work be
wasted if we cut it and wanted a backlog later? Answering it honestly meant
reading `docs/developer/job-model-decisions.md`, which I should have read before
designing. That document rejects queueing outright — ordering, starvation, and a
promise about when a job will run that we cannot keep — and puts admission
control over a pool of workers in its place. It also says a pooled *worker* is
faster because its object store is warm. I had been keeping the wrong machine
warm to solve a problem release one does not have, since release one runs one
ticket.

Cutting it removed about 200 lines and every one of those six races. `bar-j6uh`
records what the attempt found, so the backlog work starts from it.

### Four defects that only a droplet could find

The suites were green at 238 assertions through all four.

`spike-orchestrate` inherited `lima` and `qemu` from `spike-sandbox`, and
`nix/lib/lima.nix` overrides the package so it is not in the binary cache. The
first dispatch spent ten minutes building both from source on one core. The Lima
provider is now chosen when the package is built; the closure went from 2.3 GiB
to 426 MiB.

The second dispatch died with an empty log and exit status 1. I had the detached
orchestrator read its three secrets from stdin. A background job in a
non-interactive shell has stdin redirected from `/dev/null` before any explicit
redirection, so it read EOF, and `IFS= read -r … || return 1` returns without
printing anything, which `errexit` then turns into a silent exit. Two probes on a
live droplet settled it — one detached exactly as the dispatcher did, one with
stdin closed, both reading three lines, both EOF. `sandbox_launch_spike` has
always had the far-side shell read the secrets and export them, and never had
this bug. I departed from a proven pattern and paid for it.

The third died before reaching a worker: `spike-sandbox` takes its repository
from `git rev-parse --show-toplevel`, and the runner starts in the account's
home. That failure is the one worth keeping — the harness recorded
`RunNeverStarted`, pushed the row to GitHub, removed its key and deleted its
droplet, all without the laptop.

The fourth is the one to remember. Run `spk13-08` reported `RunFinished` with
exit code 0 while its branch stayed on a worker that was then destroyed.
`sandbox_pull_branch` locks on a file under a state directory that only the Lima
path ever created, so the redirection failed the whole subshell before the fetch
was attempted. Every laptop that had booted a Lima worker had that directory
already; a droplet has no such history.

### Two reviews, and what the second one found

`code-critic` ran twice. The first pass reviewed the queue design and is the
reason it was cut. The second reviewed what was actually on disk, which by then
was roughly half new — and found nine things that would bite in production.

The worst was one level up from the lost branch. `orchestrate_push_account` built
its commit from a single file, so the tokens, the cost and the window readings
`spike-run` writes into `runs/<id>/row.json` were deleted with the droplet. Every
unattended run answered none of the questions S1, SPK11 and SPK12 exist to ask,
and reported success while doing it.

Three more were cheap and dangerous: `spike-orchestrate` had no exit trap while
`spike-sandbox` has always had one, so a signal or the out-of-memory killer left
two droplets billing after the dispatch had printed that the laptop was done; the
run timeout was two hours against a push credential that dies after one; and a
lost branch recorded no reason. All four are fixed in `66ad354`, each verified by
reintroducing the defect and watching the new case fail.

The critic also named assertions in my own suites that cannot fail — a stub
logging to `/dev/null`, two checking a help message rather than a connection, two
running against a file emptied three lines earlier. Those are recorded rather
than fixed.

### A page for what is not solid

`docs/developer/known-gaps.md` holds eight entries, ordered by what they would
cost rather than where they live. It exists because the operator asked for the
weaknesses to be tracked rather than mentioned once in conversation. Four entries
were removed the day they were written, which is the page working as intended.

## What's Next

- **The lid.** Dispatch, close the laptop, open it later, then
  `spike-dispatch --collect`. That closes RSK4 and unblocks `bar-srbh`.
- **Key hygiene on the failure paths**, and the leftovers from the cut queue —
  both in `known-gaps.md`, both small.
- **A test that stands up two machines.** The largest item on that page, and the
  gap every defect this session came through.
- **Release one's remaining tickets**: `bar-2sb5` and `bar-qadv` for cost
  ceilings, `bar-zt6t` for the weekly window.

## Gaps

Everything unfinished is in [known-gaps.md](../developer/known-gaps.md) rather
than duplicated here. The two worth knowing before touching this code: nothing
tests across machine boundaries, and nothing bounds how long a droplet can live.

## Skills and meta

### Skills used

- `code-critic` — two passes — the first found eight criticals in the queue
  design and is why it was cut; the second found nine in the code that replaced
  it, including the measurement being destroyed with the droplet.
- `writing:author` — the SPK13 evidence section and `known-gaps.md`.
- `writing:handoff` — this.

### Steering

- **The operator rejected both options I offered and proposed a third.** I asked
  whether the dispatcher should be one droplet per run or one long-lived
  machine; they asked for an orchestrator that lives while it is being used and
  deletes itself when idle, and asked whether a droplet can delete itself. The
  question was better than my options — it named the property that made the
  design possible — and the shape it implied was still wrong for reasons already
  written down. Offer the options, and read the decisions that already cover them
  first.
- **"are we going to benefit from the first approach later, or would the work be
  completely wasted?"** — asked when I recommended cutting the queue. Answering
  it is what made me read `job-model-decisions.md` and find that queueing had
  already been rejected there. A design question about the future is often a
  prompt to check what the past already decided.
- **"Did code-critic went through it already?"** — asked when I offered a meat
  review. It had not: it had reviewed the design I then cut. I had said so
  earlier in the session and not repeated it at the moment it mattered. State the
  provenance of a review at the point someone is deciding whether to trust it.
- **wording/`detail-dump`** — chat replies — was: an offer to walk through a
  2,000-line diff — steered: "I think 2k lines of code is something I won't be
  able to review easily, specially if the code is bash. Give me a high (manager)
  level summary of what was done in this session, how it helps with our final
  goal, what is still not great and what would be the possible next steps" —
  rule: when a change is too large to review by reading, offer it at decision
  altitude — what landed, what it buys, what is weak, what is next — rather than
  line by line.
- **I asked for the GitHub App id without saying what it was.** The operator
  replied "Are you talking about the app.pem? or is the App id something
  different?" Naming a credential is not the same as explaining which half of a
  pair it is and whether it is secret. They then put it in
  `~/.config/barbarosa/app.id`, and it is now recorded in
  `docs/developer/push-credential.md`.

### Meta

- **A green suite is not coverage — again.** The previous handoff recorded this
  after 125 assertions passed against an image that could not boot. This session
  it happened four more times against 238. The pattern is stable enough to name:
  every defect lived on a boundary the suites stub. Recurring friction,
  `stubbed-boundary-hides-defect`.
- **Read the decisions before designing something they cover.** The queue took a
  full build-and-review cycle to arrive at a conclusion
  `job-model-decisions.md` had already written down. That document was in the
  repository the whole time and I had read part of it earlier the same session.
- **Test the mechanism a comment asserts.** I wrote that `--force` on `git add`
  was needed because the repository's `.gitignore` excludes raw captures. It is
  not: the capture sits outside the work tree, so `.gitignore` never reaches it.
  `--force` is load-bearing against `.git/info/exclude` and a global excludes
  file, which I only found by running both variants. A comment that explains the
  wrong mechanism is worse than none, because it survives review.
- **A watcher that cannot tell "not yet" from "finished" reports the wrong
  thing.** Three of mine did: one raced the dispatch and read "no droplet yet" as
  "already gone"; one read a refused connection as a deleted droplet; one read
  `tail` failing on a missing file as ssh failing. Each cost a wrong statement to
  the operator before I checked. Ask what the check returns before the thing
  exists.
- **Do not poll a background task.** The harness re-invokes on completion, and I
  spent a long stretch reading task files that had not changed. Several of those
  calls were rejected as wasted.
