# The worker

A worker is the machine a session runs on: a Lima VM on the laptop, or a
DigitalOcean droplet. Both are covered here, and so is what differs between
them.

A session never runs on the laptop itself. It is granted `bypassPermissions`
on either worker, because a session that cannot run commands under-reports
burn, and the worker is what bounds where that grant reaches.

## Nothing is mounted

`nix/packages/spike-sandbox/lima.yaml` sets `mounts: []` and
`ssh.loadDotSSHPubKeys: false`. Lima's default mounts the host home directory
read-only into the guest, which would hand an unsupervised session `~/.ssh`,
`~/.claude/.credentials.json`, and everything else under `$HOME`.

The same file drops Lima's default port forwarding and host DNS resolver. Both
are host-facing: the trailing forward rule publishes every port the guest binds
onto the host's loopback, and the host resolver hands the guest the laptop's
VPN and split-DNS view.

One host-facing default remains. The guest reaches the laptop at
`host.lima.internal` through the NAT gateway, so anything the host has bound is
one hop away from the session. Removing that means changing the network mode,
which has not been done.

## Which worker runs the task

`SANDBOX_PROVIDER` picks a Lima VM on the laptop, which is the default, or a
DigitalOcean droplet. The wrapper asks a worker for six things only: a shell,
the environment git needs to reach it, a URL for a repository path on it, how it
is identified in the account, what to tell a human taking over, and the means to
create and destroy one. Everything outside the two provider sections in
`sandbox-lib.sh` is written against those.

The droplet provider creates a machine for the run and destroys it afterwards,
and destroys only what it created. `SANDBOX_DROPLET_IP` points at a droplet the
operator made, which is neither created nor removed. Creating needs
`SANDBOX_DROPLET_IMAGE` and `SANDBOX_DROPLET_SSH_KEYS`, neither with a default:
the wrong image runs a session on something that is not a worker, and a droplet
with no key answers nobody.

`--reset` follows from that ownership. A droplet the wrapper created has no
history to clear, so the flag asks for nothing new; on the operator's droplet it
is refused rather than skipped, because quietly returning a reused machine looks
exactly like a fresh one.

A Lima VM costs nothing to leave running. A droplet bills by the hour, and a
wrapper killed outright runs no exit handler, so every droplet it creates
carries a tag:

```
doctl compute droplet list --tag-name barbarosa-worker
doctl compute droplet delete --tag-name barbarosa-worker --force
```

A run is accounted against the droplet id rather than the address, because
DigitalOcean recycles addresses and two machines weeks apart would read as one
worker. `--warm` hands the droplet over instead of destroying it, printing the
`SANDBOX_DROPLET_IP` to reuse and the command to remove it.

### What differs on a droplet

**The session runs as `worker`, an unprivileged account in the image.** Claude
Code refuses `--dangerously-skip-permissions` when the user is root,
`bypassPermissions` is what asks for that flag, and DigitalOcean's metadata
service installs SSH keys for root and nobody else — so without that account a
session on a droplet exits before it can touch the repository.
`nix/modules/nixos/worker-digitalocean.nix` gives `worker` the same keys from
the same metadata, and its home is `/home/worker`, which is why the wrapper asks
the guest for `$HOME` instead of computing it.

That account carries what Lima's guest user carries: `wheel`, passwordless sudo,
and trust from the Nix daemon. Matching them is deliberate. Containment is the
worker rather than the account inside it, so a task reaching for `sudo` behaves
the same on either provider instead of passing under Lima and failing on a
droplet.

**The wrapper chooses the droplet's host key rather than the droplet.** A
machine normally generates its own on first boot, and DigitalOcean gives the
creator no way to learn it — there is no console output to read a fingerprint
from, and the only channel to the machine is the connection the key exists to
verify. So the wrapper generates an ed25519 keypair per run, passes the private
half in the droplet's user-data, and writes the public half into a `known_hosts`
used by that run alone. The image carries no second host key for sshd to offer
instead.

That connection carries both of the run's secrets, and without the injected key
nothing established that the machine answering was the one created. Two things
follow. The key sits in the droplet's metadata, readable unauthenticated by
anything on the machine — acceptable only because the session holds passwordless
sudo and could read `/etc/ssh` anyway, which is why this is a worker's
arrangement rather than a general one. And a droplet named by
`SANDBOX_DROPLET_IP` has a key the wrapper never saw, so that connection is
unverified.

**Every guest path carries the run's label.** Under Lima each label gets its own
VM, so fixed names collided with nothing. A droplet is shared between labels and
`spike-batch` launches them concurrently, so fixed names would let a second run
clear the first's output directory, overwrite the runner script its detached job
was still reading, and check out its own branch in the tree the first was
editing — after which both wrappers collect whichever result arrived last and
record two successes from one run. Labelling the paths puts that isolation where
every provider gets it.

## How the work gets in and out

Moving the work in and out never touches GitHub, so no ssh-agent, deploy key, or
PAT is involved in it. A session that pushes to a GitHub remote of its own uses
the credential in [push-credential.md](push-credential.md), which travels the
same stdin channel as the token below.

Going in, the host pushes `HEAD` over SSH into a bare repo on the worker. The
guest clones that into a working tree and checks out `spike/<label>`. Under Lima
that SSH is the per-instance forward at `~/.lima/<instance>/ssh.config`, using a
keypair Lima generated for itself; under DigitalOcean it is a direct connection
to `root` at the droplet's address.

Coming out, the host fetches that branch from the worker's working clone.
Reviewing a run is `git log HEAD..spike/s1-01`. The wrapper counts the commits
rather than trusting the fetch, because it cut the branch itself and the fetch
succeeds whether or not the session committed anything.

The wrapper cuts the branch before the session starts rather than asking the
session to name one. Task text stays free of naming conventions, and the fetch
knows what to look for even when the run failed.

Because the guest only ever sees pushed commits, the wrapper refuses to run
with a dirty host worktree or an uncommitted task file. Otherwise a run would
silently use stale task text.

## The run outlives the connection

The job used to be one synchronous `ssh` command, which tied it to the
connection that started it. A closed laptop lid ended the run.

It is now written to the guest as a runner script and launched under `setsid`
with its three streams redirected, so sshd has nothing to hang up on when it
reaps the launching session. The exit code comes back through a file rather than
through the connection, since the connection is the thing being made disposable.
The wrapper still waits by default — polling for that file over a fresh
connection each time — so callers see the same behavior they always did.

Tested by killing the wrapper with `SIGKILL` mid-run. The guest's `spike-run`
and claude processes kept going in their own session, and `spike-sandbox
--attach` rejoined the orphaned run, waited for it, and collected both the
capture and the branch. Without `--attach` the surviving job would have been
unreachable, which is a property that is true and useless.

Waiting has a ceiling, `SANDBOX_RUN_TIMEOUT`, defaulting to two hours against a
longest-observed run of 668 seconds. It bounds the watching rather than the job:
on expiry the wrapper says where to look and leaves the run going.

## The token

`CLAUDE_CODE_OAUTH_TOKEN` is the only secret that enters the worker. The
wrapper pipes it over stdin and the guest reads it into a shell variable:

```
printf '%s\n' "$CLAUDE_CODE_OAUTH_TOKEN" |
  sandbox_ssh 'IFS= read -r CLAUDE_CODE_OAUTH_TOKEN; export ...'
```

It never reaches argv, so it stays out of `ps`, and neither side writes it to
disk. `scripts/spike-audit.sh` checks that from inside a running worker rather
than from the shape of the code. Mid-job, the token appeared in no process's
arguments and in no file under `/home`, `/root`, `/tmp`, `/var/tmp` or `/etc`.
It appeared in two process environments — `spike-run` and the claude wrapper —
which is the channel it is delivered through. The guest wrote no credentials
file, so nothing about the token outlives the run on disk.

The audit keeps the token in its own shell memory and compares with bash pattern
matches, passing its one external search a pattern through process substitution.
An audit that wrote the secret into the guest's argv or filesystem would
manufacture the finding it exists to rule out.

Guest commands go through `ssh -T` rather than `limactl shell`, which allocates
a pty when its stdout is a terminal. A pty echoes stdin back to the host, which
would print the token into scrollback and any recording of the session. `-T`
also stops the pty translating line endings in the tar stream that carries the
capture back.

The token remains a long-lived bearer credential with no session semantics.
Keeping it off disk and out of the process table is the whole mitigation. A
compromised guest reading `/proc/self/environ` mid-run still gets it.

## One VM per label

The Lima instance is named `barbarosa-worker-<label>`, lowercased with
underscores and dots folded to hyphens because Lima accepts neither. Different
labels share nothing on the guest side and can run together.

The host side is shared, so both writers there take a lock: ledger rows run to
several kilobytes and would interleave into corruption, and every `git fetch`
writes the one `FETCH_HEAD` in this repository.

Re-running a label reuses that label's VM, which keeps whatever the previous
session left in `$HOME` and under `~/.claude/projects`. Only the repository is
reset, to the pushed `base` on a fresh branch. `--reset` deletes the VM first.
The wrapper also recreates it when the built image changes, since Lima stores
the instance config at creation and would otherwise boot the old disk after an
edit to `worker.nix`.

A first run under a new label builds the image, boots, and evaluates nixpkgs
before any work starts. None of that lands in `wall_seconds`, which brackets the
`claude` call alone. It does change when the measured interval begins, by an
amount nothing records — which matters for a batch, where runs have to be live
at once. `--warm` does the setup before the clock starts.

Instances accumulate at roughly 2.8 GB each; `limactl list` and `limactl delete`
are the cleanup.

## The guest runs a different Claude Code

The guest takes `claude-code` from nixpkgs, which lagged the laptop by 2.1.140
against 2.1.218 on first boot. Every ledger row records `claude_version`, so the
skew is visible — but worker rows and laptop rows describe different binaries
and belong in separate comparisons, as do their `wall_seconds`.

The guest starts with no `~/.claude`, so no global `CLAUDE.md` and no settings
enter the system prompt. That makes a worker the cleaner measurement
environment.
