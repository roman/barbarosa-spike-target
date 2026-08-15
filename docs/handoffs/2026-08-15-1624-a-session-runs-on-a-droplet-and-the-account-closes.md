# A session runs on a droplet, and the account closes

This session took SPK13 from "the image boots" to "a job was dispatched to a
machine that is not this laptop, did what it was asked, and its work arrived
back here". Twelve commits on `master`, and two more in
`~/Projects/oss/herdr-meat-review` after the review tooling misrouted a review
into this pane and we fixed it.

`bar-bwby` is closed. `bar-y282` is still `open`, but what remains on it is no
longer about the worker: the dispatcher runs nowhere but this laptop, and every
run so far was started by hand and watched by an awake machine. barbarosa still
has no remote.

## What Was Done

### Shared one worker module between the two images

`worker-do-image.nix` had been carrying a copy of `worker.nix`'s package list,
because that module imported nixos-lima's guest module and could not travel. The
Lima-specific import moved into `worker-lima.nix`, leaving `worker.nix`
platform-neutral and imported by both images.

Both images evaluated to the same store paths after the change as before it,
which is a stronger check than a build passing: the DigitalOcean one was still
byte-for-byte the image proven to boot on 2026-08-12.

The refactor closed a latent bug the duplication had hidden. The DigitalOcean
image never set `system.stateVersion` and was silently taking whichever release
nixpkgs was current, matching the Lima worker's 25.11 only by coincidence. The
next nixpkgs bump would have split them with no warning at the point of change.
A copied package list looks like it copied everything; what it had not copied
was the setting the Lima side got from `lima.nix`.

### Gave the wrapper a provider seam

`sandbox-lib.sh` reached its worker only as a Lima VM. It now asks a worker for
a shell, the environment git needs, a URL for a path on it, an identity for the
account, a recovery hint, and a lifecycle, and dispatches each to `lima` or
`digitalocean` by `SANDBOX_PROVIDER`. Everything outside the two provider
sections no longer knows which kind of worker answered.

Widening from one worker per label to a shared droplet exposed state that had
only ever been isolated by Lima giving each label a VM of its own. The output
directory, the runner script, the guest working tree and the Claude config were
fixed names, and `spike-batch` launches labels concurrently. On one droplet a
second run would have cleared the first's output, overwritten the runner script
its detached job was still reading, and checked out its own branch in the tree
the first was editing — with both wrappers then recording a success from
whichever result arrived last. All four now carry the label.

A second defect was already live under Lima. The launch pipes both secrets into
`ssh` under `pipefail`, so a `printf` taking SIGPIPE marked the launch as failed
while the job ran on, recording `RunNeverStarted` over a live run. It now reads
ssh's own status through `PIPESTATUS`. The same race made the test suite fail
about one run in eight, on a different assertion each time; it is 0 of 40 now.

### Proved the transport, then the dispatch, on real droplets

Three droplets, each destroyed and the destruction verified twice and by a
direct fetch returning 404. Evidence is in
[spk13-do-worker-boot-proof.md](../spikes/spk13-do-worker-boot-proof.md).

The first run drove the provider's own functions rather than a
re-implementation: the reachability probe, the seeding push, the guest clone and
branch, the capture tarred back, and a commit made on the worker returning on
its branch. It closed the half of A8 that had only ever held under Lima — the
push credential reaches the guest as a name the helper expands, not a value in
`.git/config`.

The second exercised the wrapper's orchestration, which had never run outside
Lima, and found what stopped it. Claude Code refuses
`--dangerously-skip-permissions` when the user is root, `bypassPermissions` asks
for that flag, and DigitalOcean's metadata service installs an account's SSH
keys for root and nobody else. Every command on a droplet had been root's. The
account recorded `RunCrashed` with a real exit code and zero commits, which is
the record doing its job on the run that failed.

### Put an unprivileged account in the image

`worker-digitalocean.nix` creates a `worker` account and gives it the same keys
from the same metadata. The operator asked for parity with Lima rather than the
minimum: a worker is the containment and the account inside it is not, so a
session that wrecks its guest costs a droplet. `worker` is in `wheel`, wheel
sudo needs no password, and wheel is trusted by the Nix daemon — the three
things nixos-lima gives its guest.

Placement took two wrong attempts, both instructive. Declaring the policy in the
shared `worker.nix` gave Lima `["root","@wheel","@wheel"]`, since both modules
declared it, and churned the Lima image for no behaviour change. `mkDefault` was
worse: it lost to nixpkgs' own `["root"]` default and silently dropped `@wheel`
from the droplet, the one case that needed it. The settings now sit beside the
account they govern, because `worker.nix` cannot name a user and so has no
business owning user policy.

Run `spk13-02` then finished with exit code 0 in 74 seconds, and the account
recorded `RunFinished` with one commit. The branch came back carrying
`spk13-evidence.txt`.

### Fixed two bugs in the review tooling

A review of `zoo.nix` woke this pane and cost a turn before the mismatch was
spotted. `herdr-meat-review` took the pane to wake from `$HERDR_PANE_ID` and the
directory to review from `--cwd` and never checked the two agreed, and the wake
named an opaque session file rather than a repository. Wakes now name the
checkout, and a pane working on a demonstrably different project is not bound at
all. Projects are compared by their shared git directory, so an agent that moved
into a linked worktree still counts as working on what it asked for.

The operator also reported that a review opened in a monorepo subdirectory could
not be found afterwards. Measured against tuicr 0.19.1: it files a session under
the git toplevel but matches `--repo` against the exact path it is handed, so a
review opened below the root is stored in one place and searched for in another.
The watcher never binds, no comments are announced, and the closing wake tells
the agent the review never opened — after a person has read it and commented.
The watcher now asks about the root.

The repo gained `VERSION`, a `version` subcommand reading it, and
`CHANGELOG.md`, because people outside that repository run the tool and this
release changed things they can rely on.

## What's Next

- **The dispatcher.** Half of `bar-y282` and untouched. Nothing has run anywhere
  but this laptop.
- **The lid.** The definition of done. Every account row so far carries a start
  time from an awake laptop.
- **Droplet create and destroy from a script.** Done by hand three times today;
  `digitalocean_prepare_worker` and `digitalocean_reset_worker` are where it
  slots in, and `--reset` currently refuses rather than pretending.
- **`nixos-generators` is deprecated**, upstreamed into nixpkgs as of 25.05, and
  warns on every eval. Switching changes the image store path and so costs a
  repeat of the boot proof.

## Gaps

- **The droplet connection is not host-key authenticated**, and it carries both
  secrets. Closing it needs a host keypair injected through cloud-init user-data
  and pinned per run, which belongs with whoever automates droplet creation.
- **Nothing removes per-label state from a droplet that outlives a run.** Runs
  accumulate clones and out-dirs until one hits ENOSPC and is recorded as
  `RunCrashed` with a real exit code.
- **`digitalocean_worker_id` records the address**, which DigitalOcean recycles.
  Two different droplets weeks apart record as one worker. The droplet id would
  be a truer identity once creation is scripted.
- **`spike-batch` still reasons about Lima only.** Its `--count` ceiling is
  justified by this host's memory and its interrupt message says `limactl`, but
  under `digitalocean` those runs share one droplet.
- **`herdr-meat-review`'s fixes are not live.** The running tool is the old
  store path, so the misrouting recurs until it is rebuilt. Its
  `.pre-commit-config.yaml` is also a dangling symlink, so its hook does nothing;
  the gate was run by hand each time.
- **The old R2 object** `nixos-worker-25.11…qcow2.gz` is staging for an image
  that was deleted. It is inside the free tier, so it was left.

## Skills and meta

### Skills used

- `code-critic` — five passes, one per change — found two criticals the tests
  did not: guest paths that would corrupt concurrent droplet runs, and a systemd
  unit that would have bricked a droplet permanently.
- `herdr:meat-review` — five reviews — four LGTM, one substantive comment on
  comment style.
- `writing:author`, `writing:handoff` — the spike document's four evidence
  sections and this handoff.

### Steering

- **The operator rejected comments that explain a change by describing what it
  replaced.** "Adapt the comments to reflect what is, not what it was, not what
  you learned in the session." Five comments across `herdr-meat-review` had the
  fault; the same fault then recurred in barbarosa an hour later, where three
  comments still asserted "a droplet answers as root" after the change had made
  that false. Saved to memory as
  `comments-describe-what-is-not-session-history`.
- **The operator asked for wheel parity rather than the minimum account.** My
  instinct was to grant only what the wrapper needed. Their reasoning — a VM is
  the ultimate "I do not care if it bodges" scenario — is the better read of what
  the containment is for, and it removed a divergence where a task would pass on
  one provider and fail on the other.
- **I claimed `bar-bwby` had to stay open until a run happened unattended.**
  Checking it against its own written conditions showed that is `bar-y282`'s and
  `bar-srbh`'s to produce; this ticket only ever had to make the record readable.
  Read the done-conditions before asserting a ticket's state.

### Meta

- **A green suite is not evidence until it has been run more than once.** The
  suite the operator approved was failing about one run in eight from a SIGPIPE
  race in a stub. Twenty consecutive runs found it; one did not.
- **`code-critic` twice found bugs in code written to fix the bug it had just
  found.** Both times the second fault was worse than the first. A pass after
  addressing a pass is worth it on anything that touches a boundary.
- **Verifying a fix on the machine that produced the failure is cheap and
  decisive.** Creating a user by hand on the droplet that had just refused a
  session settled the shape of the fix before any code was written, and it cost
  one command on a machine already running.
