# RSK1 is settled, and both machines are leaving the laptop

This session closed the one release-one failure that cannot be walked back. SPK6
proved that an unsupervised worker can hold a write credential without leaking
it, and that GitHub refuses the destructive operations rather than trusting the
session to be polite. A8 and A9 both left the live register, and RSK1 with them.

It also built the account the other spikes are read through, and ended on a
decision that widened the next ticket: both the dispatcher and the worker move
to DigitalOcean, because a worker running as a Lima VM on the laptop sleeps when
the lid does.

Eight commits, all on `master`. barbarosa still has no remote.

## What Was Done

### Appended a weekly reading, and found the method's limit

The `spikes/s1/weekly.jsonl` series had no row since 2026-08-04. Appending one
closed the gap and exposed something the spike had assumed away: seven-day
utilization fell from 52% to 18% while the ledger stayed at 18 rows and $20.641.
Nothing was spent across those six days, so the window decayed as old usage aged
out of the rolling seven.

Differencing that pair gives a negative dollars-per-point slope, which measures
nothing. Only pairs that straddle ledger activity carry signal, and whatever
stopping rule closes SPK12 has to say so. The ticket also carried a command that
cannot run — `spike-weekly` requires `--out` and the ticket omitted it.

### Built the account of the night

`scripts/spike-account.sh` appends a row saying when a job was launched, why it
stopped, and whether it left commits. `spike-sandbox` writes that row from an
`EXIT` trap.

The trap is the design rather than a convenience. Three of the endings never
reach the end of the happy path — a refused token, a worker that will not boot,
a wrapper that gives up waiting — and a row written only on the paths that
reached a guest is missing from exactly the mornings that need one. Arming
happens before the token is checked, because an expired subscription token is
the likeliest way for an unattended night to produce nothing at all.

Every field comes from the host that launched the job. Nothing comes from the
session, and nothing from the guest's capture either: that is collected inside
the worker and is absent precisely when the night went worst. The reasoning is
in `docs/developer/account-of-the-night.md`.

Two ending names are in use that the events board does not carry —
`RunNeverStarted` and `WrapperStoppedWatching` — and `job-model-decisions.md`
records them as owed a sticky.

### Two review passes on that account, both of which found real bugs

The first `code-critic` pass found three, with reproductions: an expired token
wrote no row at all, a failed launch fell through into the wait and read the
previous run's marker, and a `SIGTERM` mid-run recorded `RunNeverStarted` over a
start time saying something had started.

The second pass found that one of my own fixes had regressed the `--attach`
path, and that the vocabulary check accepted `"RunFinished RunCrashed"` because
it tested substrings of the joined array. It also found the test suite asserting
against its own stubs — stubbing `sandbox_launch_spike` meant the suite verified
its copy of the behaviour rather than the code. Rewriting it to stub only
`sandbox_ssh` immediately failed, correctly, on a bug the earlier fix had
introduced.

Every fix is covered by a test I checked by reintroducing the fault.

### Settled SPK6, and found the mechanism was not what the assumption said

The credential decision changed mid-ticket. A8 was written around an SSH deploy
key in a per-run `ssh-agent`; the operator asked why we would exercise a deploy
key when a GitHub App was the endgame, and was right — "it was written down
first" is not a reason to test the wrong thing.

The move cost less than it looked. An app token is a single-line string, so the
existing stdin delivery and `spike-audit.sh` both carry it unchanged, where a
deploy key would have needed an `ssh-agent` and a multi-line audit. It also made
A8 stronger: the token expires in an hour, so dying with the run stopped being a
property we maintain.

`scripts/spike-push-token.sh` mints one. The registration runbook is in
`docs/developer/push-credential.md`.

**A9 does not work the way it was written.** No credential GitHub issues can
refuse a force-push. Repository rulesets do, and a ruleset is configuration on
the target repository rather than anything the credential carries. Six violation
attempts made with the app token were all refused, both controls passed, and the
refusals are captured verbatim in `docs/spikes/spk6-push-credential.md`.

That turned a proven assumption into unbuilt work. `bar-yhcu` now tracks it.

**A8 held under audit.** One real run delivered both secrets on the launch's
stdin; `spike-audit.sh` ran inside the guest against each while `claude` was
live, and returned `argv_hits 0` and `disk_hits 0` for both. The audit alone
would have left a gap, because that task never pushed — the push path was
exercised separately on the host with the same helper, and the token appeared
nowhere on disk.

Reviewing the delivery found two more defects. The credential helper was
configured for every host, so a session pushing to a mistyped remote would have
handed over the token; it is now bound to `https://github.com`. And the push
token was checked only for newlines where the subscription token gets three
checks, so a carriage return survived — invisible in a terminal, and it would
have surfaced as a bare 401.

### Decided both machines leave the laptop, and proved the image builds

The operator chose DigitalOcean for both the dispatcher and the worker, on the
grounds that a local VM has been tested as far as it can be and provisioning is
part of the workflow under test.

`nixos-generators` has a `do` format wrapping nixpkgs' `digital-ocean-image.nix`.
`nix/packages/worker-do-image.nix` builds a 661 MB gzipped qcow2 with
`claude-code` in its closure. It is marked provisional: it duplicates the package
list from `nix/modules/nixos/worker.nix`, which cannot be imported as it stands
because that module pulls in `${inputs.nixos-lima}/lima.nix`.

`bar-y282` widened to match, and now asks what has to stay awake for a night to
happen rather than only where the dispatcher lives.

### Cleaned up

The worker VM, the spike target's branches and both its rulesets are gone. The
ruleset definitions moved into the spike document first — captured refusals mean
nothing without knowing what refused them, and the repository was about to stop
being somewhere anyone could look.

## What's Next

- **Start `bar-y282`.** It is the only thing standing between here and a real
  night. Blocked on `bar-bwby`, which stays in progress until an unattended run
  exercises the account.
- **Refactor the two worker images onto one module** when SPK13 starts. Deferred
  deliberately; the shape depends on decisions that ticket has not made.
- **`bar-2sb5` (SPK11) is open again.** It was closed as not real work, on the
  grounds that no provider was chosen and every worker was local. Both premises
  stopped holding within the hour. `s-1vcpu-2gb` is $0.0179 an hour.
- **`bar-yhcu`** — nothing configures a ruleset on any repository, so anything
  barbarosa is pointed at today is unprotected.

## Gaps

- **`~/.config/barbarosa/oauth.token`** holds a long-lived subscription
  credential, written to disk because the wrapper needs it and shell state does
  not survive between tool calls. Nothing needs it now. `app.pem` beside it
  should stay.
- **`roman/barbarosa-spike-target` still exists.** The `gh` token has no
  `delete_repo` scope, so it needs removing by hand.
- **Six stale image stamps** in `~/.local/state/barbarosa/` from workers deleted
  long ago. Inert, and the wrapper never cleans them up.
- **The word "night" is doing too much.** It names both the artifact and the
  unattended period, and a row is written per wrapper invocation rather than per
  night. Those coincide only while release one runs one job. The operator judged
  a rename not worth it yet; `run record` was the candidate.
- **The threat model changes with the move to DigitalOcean** and nothing has
  been written about it. `lima.yaml`'s containment existed to protect the laptop
  from the guest. A droplet has no laptop to protect, and has a public address
  and a bill instead.

## Skills and meta

### Skills used

- `writing:author` — the account and push-credential design docs — both landed
  without a rewrite pass.
- `writing:ticket` — `bar-yhcu` — the "name what is unsettled" section carried
  the four open questions that would otherwise have been assumed.
- `code-critic` — four passes across the account and the credential work — found
  eight defects with reproductions, three of which were live leaks or wrong
  records rather than style.

### Steering

- **`code-critic` proposed removing the `ACCOUNT_ENDING` assignment at the
  timeout site as redundant.** It was redundant only on the launch path;
  `--attach` never calls launch, so a timed-out attach then recorded
  `RunNeverStarted` against its own detail saying a job was still running. I
  applied the suggestion, the second pass caught the regression. The lesson is
  that "redundant" needs checking against every caller, not the one in front of
  you.
- **The operator overrode the credential choice** from SSH deploy key to GitHub
  App, against a ticket and five documents that said `ssh-agent`. The override
  was right and cheaper. Written-down-first is not evidence.

### Meta

- **A test that stubs the function under test proves nothing, and looks
  identical to one that works.** Two suites passed against their own stubs this
  session. Both were caught by the same move: stub the outermost collaborator —
  `sandbox_ssh`, `curl` — and let the real code run. The cheap check for whether
  a test is real is to reintroduce the fault and watch it fail, which caught one
  case where a mutation silently failed to apply and the "verification" proved
  nothing.
- **`perl -0pi -e` mutations for testing test sensitivity failed silently three
  times**, reporting success while changing nothing. Every apparent
  "test still passes without the fix" result needs the mutation confirmed with
  `grep` before it is believed. The `Edit` tool is the reliable way to do this.
