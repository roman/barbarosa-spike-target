# The worker VM

**Status:** built · unproven against a real run · 2026-07-25

Spike tasks run inside a Lima NixOS VM rather than on the laptop. The session
is granted `bypassPermissions` either way, since a session that cannot run
commands under-reports burn. The VM bounds where that grant reaches.

The same machine definition is the prerequisite
[risks-and-spikes.md](risks-and-spikes.md) names for S3 and S4, so standing it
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

## How the work gets in and out

Git never touches GitHub, so no ssh-agent, deploy key, or PAT is involved.

Going in, the host pushes `HEAD` over Lima's per-instance SSH forward
(`~/.lima/<instance>/ssh.config`, which uses a keypair Lima generated for
itself) into a bare repo inside the guest. The guest clones that into a working
tree and checks out `spike/<label>`.

Coming out, the host fetches that branch from the guest's working clone.
Reviewing a run is `git log HEAD..spike/s1-01`. The wrapper counts the commits
rather than trusting the fetch, because it cut the branch itself and the fetch
succeeds whether or not the session committed anything.

The wrapper cuts the branch before the session starts rather than asking the
session to name one. Task text stays free of naming conventions, and the fetch
knows what to look for even when the run failed.

Because the guest only ever sees pushed commits, the wrapper refuses to run
with a dirty host worktree or an uncommitted task file. Otherwise a run would
silently use stale task text.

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

## The instance persists between runs

One named instance, `barbarosa-worker`, is reused. Run N+1 starts on a guest
that run N could write to: `$HOME` leftovers, transcripts under
`~/.claude/projects`, a modified nix profile. Only the repository is reset,
back to the pushed `base` on a fresh branch.

`--reset` deletes the VM first, for a run that must start clean. The wrapper
also recreates the VM on its own when the built image changes, since Lima
stores the instance config at creation and would otherwise keep booting the old
disk after an edit to `worker.nix`.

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
