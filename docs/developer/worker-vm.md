# The worker VM

**Status:** built · unproven against a real run · 2026-07-25

Spike tasks run inside a Lima NixOS VM rather than on the laptop. The session
is granted `bypassPermissions` either way, since a session that cannot run
commands under-reports burn. The VM bounds where that grant reaches.

The same machine definition is the prerequisite
[risks-and-spikes.md](../product-manager/archive/2026-08-04-risks-and-spikes.md) names for S3 and S4, so standing it
up locally settles those two without a DigitalOcean droplet.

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

`SANDBOX_PROVIDER` picks between a Lima VM on the laptop, which is the default,
and a DigitalOcean droplet named by `SANDBOX_DROPLET_IP`. The wrapper asks a
worker only for a shell, the environment git needs to reach it, a URL for a
repository path on it, how it is identified in the account, what to tell a human
who has to take over, and the means to bring one up and tear one down.
Everything outside the two provider sections in `sandbox-lib.sh` is written
against those.

The droplet provider creates a machine for the run and destroys it when the run
ends. It destroys only what it created: setting `SANDBOX_DROPLET_IP` points the
wrapper at a droplet the operator made, and that one is neither created nor
removed. Creating needs `SANDBOX_DROPLET_IMAGE` and `SANDBOX_DROPLET_SSH_KEYS`,
neither of which has a default — the wrong image runs a session on something
that is not a worker, and a droplet with no key answers nobody.

`--reset` follows from that ownership. A droplet the wrapper creates is one no
earlier session has touched, so the flag asks for nothing new. The operator's is
refused rather than skipped, because quietly returning a reused droplet would
look exactly like a fresh one.

A Lima VM costs nothing to leave running. A droplet bills by the hour, and a
wrapper that is killed outright runs no exit handler, so every droplet it
creates carries the tag `barbarosa-worker`:

```
doctl compute droplet list --tag-name barbarosa-worker
doctl compute droplet delete --tag-name barbarosa-worker --force
```

Two consequences of creating rather than adopting. A run is accounted against
the droplet id instead of the address, since DigitalOcean recycles addresses and
two machines weeks apart would otherwise read as one worker. And `--warm` hands
the droplet over instead of destroying it, printing the `SANDBOX_DROPLET_IP` to
reuse and the command to remove it — leaving a prepared worker behind is what
warming is for.

Several things differ under a droplet and are worth knowing.

The session runs as `worker`, an unprivileged account
`nix/modules/nixos/worker-digitalocean.nix` puts in the image. This is not a
preference. Claude Code refuses `--dangerously-skip-permissions` when the user
is root, `bypassPermissions` is what asks for that flag, and DigitalOcean's
metadata service installs the account's SSH keys for root and nobody else — so
without the account, a session on a droplet exits before it can touch the
repository. The module gives `worker` the same keys from the same metadata, and
the wrapper connects as it. Lima never needed this because its guest is already
an ordinary user.

That account has what Lima's guest user has: `wheel`, passwordless sudo, and
trust from the Nix daemon. Matching them is deliberate. The containment is the
worker rather than the account inside it, and a session that wrecks its guest
costs a droplet — so a task that reaches for `sudo` behaves the same on either
provider instead of passing under Lima and failing on a droplet.

That user's home is `/home/worker` rather than a suffixed Lima home, which is
why the wrapper asks the guest for `$HOME` instead of computing it.

The droplet's host key is chosen by the wrapper rather than by the droplet. A
machine normally generates its own on first boot, and DigitalOcean gives the
creator no way to learn it — there is no console output to read a fingerprint
from, and the only channel to the machine is the connection the key exists to
verify. So the wrapper generates an ed25519 keypair per run, passes the private
half in the droplet's user-data, and writes the public half into a `known_hosts`
used by that run alone. `worker-digitalocean.nix` installs it before sshd
starts, and the image carries no second host key of another type for sshd to
offer instead.

This matters because that connection carries both of the run's secrets. Without
it nothing proved the machine answering was the one that had been created.

Two consequences worth knowing. The key sits in the droplet's metadata, readable
unauthenticated by anything on the machine; that costs nothing here, since the
session holds passwordless sudo and could read `/etc/ssh` anyway, but it is why
this is a worker's arrangement rather than a general one. And a droplet named by
`SANDBOX_DROPLET_IP` keeps the old behaviour — its key is one the wrapper never
saw, so there is nothing to check against and the connection is unverified.

Every guest path carries the run's label, and that is why. Under Lima each label
gets its own VM, so the output directory, the runner script and the working tree
could be fixed names and nothing collided. A droplet is shared between labels,
and `spike-batch` launches them concurrently — so with fixed names a second run
would clear the first's output directory, overwrite the runner script its
detached job was still reading, and check out its own branch in the working tree
the first was editing. Both wrappers would then collect whichever exit code and
ledger row arrived last, and record two successes from one result. Naming the
paths for the label puts that isolation where every provider gets it, rather
than resting it on a per-label VM that only one provider has.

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

`CLAUDE_CODE_OAUTH_TOKEN` is the only secret that enters the VM. The wrapper
pipes it over stdin and the guest reads it into a shell variable:

```
printf '%s\n' "$CLAUDE_CODE_OAUTH_TOKEN" |
  sandbox_ssh 'IFS= read -r CLAUDE_CODE_OAUTH_TOKEN; export ...'
```

It never reaches argv, so it stays out of `ps` on the worker, and neither the
wrapper nor the guest writes it to disk. That is the property A6 asserts, so S4
tests this wrapper directly.

`scripts/spike-audit.sh` now checks it from inside a worker rather than from the
shape of the code. Run against a guest mid-job, the token appeared in no
process's arguments and in no file under `/home`, `/root`, `/tmp`, `/var/tmp` or
`/etc`. It appeared in two process environments — `spike-run` and the claude
wrapper — which is the channel it is delivered through and the one exposure the
section below already names. Worth stating separately: the guest wrote no
credentials file, so nothing about the token outlives the run on disk.

The audit takes the token on stdin and keeps it in the shell's own memory. Every
comparison is a bash pattern match, and the single external search takes its
pattern through a process substitution, because an audit that wrote the secret
into the guest's argv or filesystem would manufacture the finding it exists to
rule out.

Guest commands go through `ssh -T` rather than `limactl shell`. limactl
allocates a pty when its own stdout is a terminal, and a pty echoes stdin back
to the host — printing the token into scrollback, tmux logs, and anything
recording the session. `-T` settles that instead of depending on an isatty
check. It also keeps the pty from translating line endings in the tar stream
that carries the capture back.

The rest of the VM setup came from the socrates sandbox, which passes the token
through `limactl shell -- env "CLAUDE_CODE_OAUTH_TOKEN=..."` and so puts it in
guest argv. Adopting that would have left S4 verifying a claim its own harness
broke.

The token is still a long-lived bearer credential with no session semantics.
Keeping it off the worker's disk and out of its process table is the whole
mitigation. A compromised guest that reads `/proc/self/environ` during a run
still gets it.

## One VM per label

The instance is named `barbarosa-worker-<label>`, lowercased with underscores
and dots folded to hyphens, since Lima accepts neither. Runs with different
labels therefore share nothing on the guest side and can be launched together,
which is what A1 needs: the question is whether the token's rate window caps
parallelism ahead of the worker count, and one worker cannot ask it.

The host side is shared, so both writers there take a lock. Ledger rows run to
several kilobytes and would interleave into corruption otherwise, and every
`git fetch` writes the one `FETCH_HEAD` in this repository even when the runs
fetch different branches.

Re-running the same label reuses that label's VM. Its guest keeps whatever the
previous session left in `$HOME` and under `~/.claude/projects`; only the
repository is reset, back to the pushed `base` on a fresh branch. `--reset`
deletes the VM first. The wrapper also recreates it when the built image
changes, since Lima stores the instance config at creation and would otherwise
keep booting the old disk after an edit to `worker.nix`.

Each VM holds its own nix store, so the first run under a new label builds the
image, boots, and evaluates nixpkgs before any work starts. None of that lands
in `wall_seconds`, which brackets the `claude` call alone: across the runs
recorded so far it sits within a second of the `duration_ms` the CLI reports
for itself. What setup does change is *when* the measured interval begins, and
by an amount nothing records.

That only matters for a batch, where runs have to be live at the same moment.
`--warm` builds the image, boots the worker and seeds the repository without
running anything, so the setup happens before the clock starts.

Instances accumulate one per label, at roughly 2.8 GB each. `limactl list` and
`limactl delete <name>` are the cleanup.

## The guest runs a different Claude Code

The guest takes `claude-code` from nixpkgs, which lagged the laptop's install
by 2.1.140 against 2.1.218 on the first boot. Every row records
`claude_version`, so the skew is visible, but rows from the VM and rows from
the laptop describe different binaries and belong in separate comparisons.

The guest also starts with no `~/.claude` at all, so `config_digest` is the
digest of empty input. That makes the VM the cleaner measurement environment:
no global `CLAUDE.md` and no settings enter the system prompt.

## Cost

The cost is wall time. The first invocation builds a qcow2 image and boots a
VM, and the first run inside the guest downloads a closure to build
`spike-run`. The model side decides token burn, so S1's numbers carry over.
`wall_seconds` is only comparable within one environment: VM rows against VM
rows.
