# The worker boots on DigitalOcean, and the night became a run

This session removed the assumption every remaining step of SPK13 was resting
on. The DigitalOcean worker image had been proven to build on 2026-08-09 and
nothing beyond that, so the transport work, the dispatcher and the closed-lid
run were all stacked on a guess. The image boots, runs a headless session, and
holds the credential off argv and off disk exactly as it does under Lima.

It also retired the night metaphor across the live documents, and moved image
hosting off DigitalOcean Spaces onto Cloudflare R2 after the cleanup exposed
that idle storage was the only thing this account had ever actually spent money
on.

`bar-y282` is still `open` and none of its four done-conditions are met. Today
was the cheap fifth of it.

Two commits, both on `master`. barbarosa still has no remote.

## What Was Done

### Renamed the night metaphor to a run

The operator asked for it directly, and the previous handoff had already flagged
that "night" named two things at once — the artifact recording what happened and
the unattended period it happened in.

The rename covered 25 files: the product-manager and developer documents, the
tickets, the shell comments and test names, and the brief. `morning` and
`overnight` went with it, since they carry the same metaphor. The handoffs kept
their wording, being dated records of sessions that used the old term; the one
exception was a path pointing at `account-of-the-night.md`, which was corrected
because a broken pointer is a defect rather than a record.

"Run" was already the board's noun for one job execution, in `RunFinished` and
`RunNeverStarted`. Collapsing the two terms is accurate while one wrapper
invocation dispatches one job, and it makes `RunNeverStarted` read as the thing
it always meant. The handful of sentences that leaned on the distinction were
rewritten rather than substituted — `spike-account.sh` would otherwise have said
"a run that never got as far as a run".

Both shell suites passed unchanged, 36 assertions in `spike-account` and 50 in
`sandbox-lib`.

### Weighed fly.io and stayed on DigitalOcean

The operator raised Fly as an alternative before committing to the DO work. Fly
is the better platform for what barbarosa becomes and the wrong one for what
release one asks. Its Machines API answers "how is a machine created and
destroyed" as a first-class feature, stopped machines cost only their rootfs
rather than full price, and apps get no public IP by default — which is most of
the containment question `bar-y282` raises.

Against that, `nixos-generators` has no Fly format, Fly supplies the kernel and
runs its own init, and the whole SSH-in-and-git-fetch-out transport in
`sandbox-lib.sh` would need replacing along with a re-audit of A8 against
environment-variable secrets. Release one is an MVPe about whether the box
holds, and a platform change puts a second variable inside the experiment.

The decision was to revisit Fly after release one, not now.

### Proved the image boots, and re-audited A8 on the new platform

The full path ran end to end: build, upload, import, create a droplet, four
checks, destroy. Evidence and measurements are in
[spk13-do-worker-boot-proof.md](../spikes/spk13-do-worker-boot-proof.md).

NixOS 25.11 came up on an `s-1vcpu-2gb` in sfo3. The root disk resized itself
from the image's 7 GB to the droplet's 50 and the SSH key arrived from DO's
metadata service, both from `digital-ocean-config.nix`, which the `do` format
pulls in through `digital-ocean-image.nix`. Neither had been observed working. A
cold worker was reachable 74 seconds from nothing.

The audit is the part worth keeping. A8 had only ever been established on Lima,
so a different kernel and init made it a claim again. A session was launched
detached under `setsid` as the wrapper does it, and `spike-audit.sh` ran inside
the guest while three `claude` processes held the token: `argv_hits 0`,
`disk_hits 0`, matching Lima exactly. The detached session also finished on its
own, which is worth recording separately because the entire wrapper design
assumes `setsid` survival.

The droplet lived 236 seconds and was destroyed.

### Moved image hosting to Cloudflare R2 and cut the standing bill

`doctl compute image create` has no file upload — `--image-url` is required — so
the image has to be reachable somewhere for the minutes an import takes. That
was a Spaces bucket costing $5.00 a month as a flat base to hold half a gigabyte
against the 250 GiB it includes.

The inventory turned up more than that. A `nixos-snapshot` of a droplet that no
longer existed and the `nixos-2505` custom image had both been billing since
2025-10-23 with nothing tracking them. Standing spend was $5.54 a month, of
which the Spaces base was 93%.

We moved the image to R2, where 661 MB sits inside a 10 GB free tier, and proved
DigitalOcean can import from an R2 presigned URL rather than assuming it — an
import from R2 took 553 seconds against 252 from Spaces. Then we deleted the two
October artifacts, both Spaces objects, the bucket and its access key. Standing
spend is now $0.16 a month, the one retained worker image.

Two billing facts are worth carrying: Spaces prorates hourly, and deleting the
last bucket ends the subscription on its own. The separate-cancellation trap I
expected to warn about does not exist here.

**The image cannot be hosted openly.** `claude-code` is unfree and the flake
sets `allowUnfreePredicate` for it, so a public GitHub release asset or a
public-read bucket would redistribute a proprietary package. That ruled out most
of the free hosting answers and is why this ended on object storage.

## What's Next

- **Share the module.** `worker.nix` is 18 lines and `worker-do-image.nix`
  duplicates 11 of them. The ticket asks for it explicitly.
- **The transport seam in `sandbox-lib.sh`.** Still entirely Lima-shaped —
  `limactl shell`, `lima-$INSTANCE` git remotes, `SANDBOX_LIMA_YAML`. This is
  the bulk of `bar-y282` and the only part with real risk, because it rewrites
  working code whose tests assert Lima-shaped behaviour. It also unblocks
  `bar-bwby`, since no account row can be written for a DO run until the wrapper
  can reach one.
- **Droplet create and destroy from a script.** Done by hand today; closes one
  of the ticket's open questions and feeds `bar-2sb5`.
- **The dispatcher.** Untouched. Half the ticket.
- **The run with the lid closed**, which is the definition of done.

## Gaps

- **Half of A8 is still Lima-only.** Only the subscription token was delivered
  and audited on DigitalOcean. The push credential travels the same path by
  design, but that is the claim A8 exists to test rather than assume.
- **No session that writes has run on a droplet.** Both runs used
  `--permission-mode plan`. A real job edits files.
- **The Spaces access key `DO00WHPWVJKK8UZPXRAQ` cannot be confirmed deleted.**
  Once the last bucket goes, `/v2/spaces/keys` returns 404 for both list and
  delete. It has nothing to authenticate against, but that is weaker than
  knowing it is gone. Check the control panel for certainty.
- **The R2 import is 2.2× slower than Spaces** and the cause is unknown. The
  pre-fetch `NEW` phase ran 95 seconds against roughly 16. It only happens on
  nixpkgs bumps, so it was not worth chasing today.
- **`323e752`, the rename, never had a meat review.** Only the boot proof commit
  was reviewed.
- **`bar-bwby` stays `in_progress`**, waiting on an unattended run to exercise
  the account.

## Skills and meta

### Skills used

- `writing:author` — the SPK13 spike document — landed well, then needed its
  whole hosting section rewritten when R2 replaced Spaces later in the session.
- `herdr:meat-review` — one round on the boot proof commit — one substantive
  comment, on the commit message rather than the diff.
- `writing:handoff` — this document.

### Steering

- **I claimed `doctl` was unauthenticated because `~/.config/doctl/` did not
  exist.** The operator pushed back and `doctl account get` worked on the first
  try. Inferring a tool's state from the filesystem is not testing it, and the
  test was one command.
- **I framed Fly Machines as an "OCI container image" opposite DigitalOcean's
  "qcow2 disk image"**, which implied a container-versus-VM split that does not
  exist. Fly Machines are Firecracker microVMs. The operator caught it. The real
  axis is who owns the kernel and init, and on Fly that is Fly. The conclusion
  survived the correction; the reasoning behind it did not, and the corrected
  version gave Fly a point on containment that the wrong framing had hidden.
- **The review comment said the commit message was too long.** My first draft
  reply still carried every measurement. The full comment asked for what and
  why rather than how, which cut far more than the paragraph limit alone.

### Meta

- **A review comment read while the review is open can be shorter than the same
  comment read after it closes.** The first read showed two sentences; the
  closed read showed three, and the third changed the work. Re-read comments
  after the closing wake rather than acting on the mid-review copy.
- **A commit-message comment cannot be addressed in a new commit.** The rule
  that review comments go in follow-up commits assumes the comment is on the
  diff. This one forced an `--amend` plus `git update-ref refs/reviews/2 HEAD`
  to keep the next review from replaying the change.
- **A listing taken immediately after a destructive operation lied.** `s3cmd rb`
  reported the bucket removed and the next `ls` still showed it. A second check
  showed it gone and 404ing. Verify destructive operations twice rather than
  trusting the first read.
- **Secrets went to `s3cmd` and `awscli` through config files rather than
  flags**, because a secret in argv is precisely the exposure `spike-audit.sh`
  exists to detect. Worth keeping as a habit in this repo specifically.
