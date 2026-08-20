# SPK13 — the DigitalOcean worker boots

**Status:** closed · the lid run on 2026-08-18 answered A17 and shut RSK4 · runs 2026-08-12 to 2026-08-18
**Image:** `nixos-worker-hostkey2-25.11.20260706.cd648d6`, DO image id 241333869, sfo3
**Droplets:** `s-1vcpu-2gb` in sfo3; every one created was destroyed, and each destruction verified
**Image host:** Cloudflare R2, `s3://barbarosa-images` (DO Spaces retired)

The DigitalOcean worker image was proven to build on 2026-08-09 and never proven
to do anything else. Every step of SPK13 sits on top of it booting and running
`claude -p`, and that had not been tested. This run tested it.

It boots, the toolchain is there, a headless session runs, and the credential
stays off argv and off disk exactly as it does on Lima. What this run does not
touch is the dispatcher, the closed lid, or anything that makes a run
unattended. It moves one assumption out of the way, and it is a small one.

## Getting the image to DigitalOcean

`nix build .#worker-do-image` produces a 692,842,557 byte gzipped qcow2 with
`claude-code` 2.1.140 in its closure. DigitalOcean will only import a custom
image from a URL — `doctl compute image create` has no file upload and
`--image-url` is required — so the file has to be reachable somewhere for the
few minutes the import takes.

It was staged twice, which turned into an accidental comparison:

| Host | Upload | DO import |
|------|--------|-----------|
| DO Spaces | 31s at 21.3 MB/s | **252s** |
| Cloudflare R2 | 30s | **553s** |

R2 is where it lives now, and the import is consistently the slow half. The
`NEW` phase before DO starts fetching ran about 16 seconds from Spaces and 95
from R2. Both produced a working image, so this is a wait rather than a problem,
and the step happens on nixpkgs bumps rather than on every run.

The tooling differs more than the endpoint does. `s3cmd signurl` emits an
`http://` URL even with `use_https = True`, and DigitalOcean answers that with a
302 — `curl -L` follows it, so testing by hand looks fine, and whether DO's
importer follows it was never established because the scheme was rewritten
first. `aws s3 presign` emits `https` correctly. `s3cmd` is also a poor fit for
R2 for a second reason: R2 requires SigV4 and `s3cmd` folds Cloudflare's
`cf-ray` response header into the signature. Use `awscli` against R2 and the
whole class of problem disappears.

**The image cannot be hosted openly.** `claude-code` is unfree — the flake sets
`allowUnfreePredicate` for it — so an image with it in the closure cannot go on
a public GitHub release or a public-read bucket without redistributing a
proprietary package. A presigned URL is a different thing: unlisted, expiring,
fetched once. That constraint rules out most of the free hosting answers and is
why this ended on object storage rather than somewhere simpler.

Both the object and the image carry the full revision rather than a series name.
`nixos-2505` gives no way to tell two 25.05 builds apart, and a second image is
coming for the dispatcher.

## What the droplet did

The droplet reached `active` **30 seconds** after the create call and accepted
SSH **44 seconds** after that, so a cold worker is reachable about **74 seconds**
from nothing. The root filesystem had already grown from the image's 7 GB to the
droplet's full 50 GB, and the SSH key arrived from DO's metadata service. Both
come from `digital-ocean-config.nix`, which `nixos-generators`' `do` format
pulls in through `digital-ocean-image.nix`, and neither had been observed
working.

```
NixOS 25.11 (Xantusia), kernel 6.12.93
claude 2.1.140 · git 2.51.2 · jq 1.8.1 · ripgrep 15.1.0 · nix 2.31.5
```

A headless session returned on the first attempt:

```
{"is_error":false,"subtype":"success","result":"BOOT PROOF OK",
 "total_cost_usd":0.07237725,"duration_ms":1876,"num_turns":1}
```

The token crossed on stdin and was read into a shell variable in the guest, the
same way `sandbox-lib.sh` delivers it. Nothing about that delivery was adapted
for DigitalOcean, which is the point: the mechanism A8 was audited against is
the mechanism that ran here.

## The audit, which is the part worth reading

A8 says the credential stays out of argv and off disk. That was established on
Lima and nowhere else. A guest is a different substrate — different kernel,
different init, different filesystem layout — so the property was a claim again
rather than a fact.

A second session was launched detached under `setsid`, as the wrapper does it,
and `spike-audit.sh` ran inside the guest while three `claude` processes were
alive and holding the token:

```
{"argv_hits":0,"environ_hits":3,"disk_hits":0,
 "searched_roots":["/home","/root","/tmp","/var/tmp","/etc"],
 "argv_processes":[],"environ_processes":["bash",".claude-wrapped","bash"],
 "disk_paths":[]}
```

Identical to the Lima result. `environ_hits` is expected to be non-zero, because
the environment is the channel the token is delivered through.

The detached session also finished on its own — 30.8 seconds, three turns,
`is_error: false` — which is worth recording separately. `setsid` detachment is
what lets a job outlive the connection that started it, and the whole wrapper
design assumes it. On a droplet it holds. A sweep for `sk-ant-` across `/root`,
`/tmp`, `/home` and `/etc` after the run found nothing.

## What it cost

The droplet lived 236 seconds, which is $0.00117 of compute at $0.0179 an hour.
That number is too small to be interesting on its own. It is recorded because
SPK11 has no measured DigitalOcean reading at all, and this is the first one.

The interesting cost was already there before this run started.

| Artifact | Size | Monthly | |
|----------|------|---------|---|
| `nixos-snapshot`, from a droplet that no longer exists | 4.73 GB | $0.28 | deleted |
| `nixos-2505` | 1.72 GB | $0.10 | deleted |
| Spaces subscription, holding 0.5 GB against 250 GiB included | — | $5.00 | deleted |
| `nixos-worker-25.11.20260706.cd648d6` | 2.62 GB | $0.16 | kept |
| Cloudflare R2, 661 MB against a 10 GB free tier | 0.66 GB | $0.00 | kept |

Images and snapshots bill at $0.06/GB/month. Spaces billed $5.00/month as a flat
base while the bucket used a fifth of one percent of what that bought.

The first two artifacts were dated 2025-10-23 and had been billing ever since,
tracked by nothing. RSK2 is written around cloud spend running away during a
run, and every dollar DigitalOcean had actually taken from this project went on
storage nobody was watching. That is the same failure with a different shape,
and `bar-2sb5` now carries it.

Cleanup dropped the standing bill from $5.54 to $0.16 a month. Spaces prorates
hourly and deleting the last bucket ends the subscription on its own, so there
was no separate cancellation to forget — worth knowing, because that is the
usual shape of this trap and it is not the shape here.

One loose end: the Spaces access key `DO00WHPWVJKK8UZPXRAQ` cannot be confirmed
deleted. Once the last bucket goes, the whole `/v2/spaces/keys` API returns 404,
so the key can be neither listed nor deleted through `doctl`. It has nothing to
authenticate against, but "the API stopped acknowledging it" is weaker than
"it is gone".

## The transport, proved on 2026-08-15

The section above records a worker that boots. It says nothing about the
wrapper being able to drive one, because at the time `sandbox-lib.sh` could
not: it was built on `limactl shell` and `lima-$INSTANCE` git remotes. That
wrapper now reaches a worker through a provider seam, and this is the run that
checked the DigitalOcean half of it against a real droplet rather than against
the suite's stubs.

Droplet `592694751` at `146.190.58.78`, an `s-1vcpu-2gb` in `sfo3` created from
image `240833320` — the same image the boot proof used. SSH answered 10 seconds
after the droplet reported active, against the 44 seconds recorded on
2026-08-12; the image is the same, so the difference is DigitalOcean's, not
ours, and one observation of each is not a measurement.

What ran was the wrapper's own functions with `SANDBOX_PROVIDER=digitalocean`,
not a re-implementation of them, so what passed is what a run would execute:

| Step | Result |
|------|--------|
| `sandbox_worker_id` | `digitalocean:146.190.58.78` |
| `sandbox_shell_hint` | `ssh root@146.190.58.78` |
| `sandbox_guest_url` | `root@146.190.58.78:/some/path` |
| `sandbox_prepare_worker` | reachable, and `nix`, `git` and `claude` all answer |
| `$HOME` on the guest | `/root` — asked for, not computed |
| `sandbox_seed_project` | bare repo, push, clone, branch, credential helper |
| `sandbox_pull_capture` | ledger row and run files tarred back |
| `sandbox_pull_branch` | one commit returned and counted |

Two results are worth more than the table gives them.

**The push credential holds its shape on DigitalOcean.** The helper the guest
was given reads `password=$BARBAROSA_PUSH_TOKEN` — the name, unexpanded — and a
search of `.git/config` for a credential found none. That is the half of A8
the boot proof left Lima-only. It is not the whole of A8: no token was minted
and nothing was pushed to GitHub, so what is established is that the credential
is delivered without landing at rest, not that it is refused where it should be.

**A session that writes got its work back.** A commit made in the guest's
working tree came home on `spike/seam-proof` and was counted. The boot proof
ran only under `--permission-mode plan`, so this is the first time a change
made on a droplet has been observed returning.

Per-label isolation was confirmed on the machine rather than inferred:
`/root/barbarosa-seam-proof`, its bare repo beside it, and
`/tmp/spike-out-seam-proof`. Under Lima those names could have been constants,
because each label got a VM of its own; a droplet is shared between labels and
`spike-batch` launches them together.

The droplet lived about 13 minutes and cost roughly $0.004. It was destroyed,
and the destruction verified twice and then by a direct fetch returning 404 —
a listing taken immediately after a delete has lied here before.

**What this run did not cover** is the wrapper's own orchestration: it never
launched a detached job, never polled for the marker, and never wrote an
account row, because no subscription token was in the environment. Those are
the paths that changed most recently, so they are the ones least covered by
having run everything around them.

## The dispatch, and what it found on 2026-08-15

The wrapper can launch a job on a droplet, watch it, and account for it. The
image cannot run one, because Claude Code refuses `bypassPermissions` when the
user is root, and root is who DigitalOcean logs you in as.

Droplet `592696428` at `143.198.139.74`, again an `s-1vcpu-2gb` in `sfo3` from
image `240833320`, reachable 15 seconds after it reported active. The run was
`spike-sandbox --label spk13-01 --model sonnet --permission-mode
bypassPermissions --max-budget-usd 0.50`, against
[the task](../spikes/tasks/spk13-01.md), which asks for one throwaway commit.

Everything the wrapper does worked:

```
>>> Worker: digitalocean:143.198.139.74
>>> Seeding repository into worker
>>> Launching spk13-01 on worker (model: sonnet, mode: bypassPermissions)
>>> Waiting for spk13-01 (detached; polling every 10s)
>>> spk13-01 finished after 64s with exit code 1
>>> Retrieving capture from worker
>>> Ledger row appended to spikes/spk13/ledger.jsonl
>>> Session committed nothing; branch 'spike/spk13-01' matches HEAD
```

and the row it wrote is the one `bar-bwby` exists to produce:

```json
{"label":"spk13-01","worker":"digitalocean:143.198.139.74",
 "branch":"spike/spk13-01","started_at":"2026-08-15T22:05:55Z",
 "ended_at":"2026-08-15T22:07:00Z","ending":"RunCrashed","exit_code":1,
 "commits":0,"detail":null}
```

That is the whole of the orchestration: the runner written to the guest, both
secrets piped over stdin, the `setsid` detach, the marker polled for over fresh
connections, the capture tarred back, the branch fetched, and a row that says
when the job started and how it ended. None of it had run outside Lima before,
and the launch is the part that had changed most recently.

**The session was refused before it did anything.** `stderr.log` in the capture
holds one line:

```
--dangerously-skip-permissions cannot be used with root/sudo privileges for
security reasons
```

`bypassPermissions` maps onto that flag, and Claude Code will not accept it from
root. Lima never showed this because its guest is an ordinary user with a
suffixed home; DigitalOcean's metadata service installs the SSH key for root, so
every command in every run here has been root's. The refusal is immediate, which
is why `row.json` carries no duration and no cost — the run drew nothing from
the allowance.

The fix is a non-root user, and that is checked rather than assumed. On the same
droplet, a `worker` account created with `useradd` ran `claude -p` under
`bypassPermissions` and answered:

```
ok
```

So the worker image needs a user for sessions to run as, and the DigitalOcean
provider needs to reach the guest as that user rather than as root. That is
image work: the module gains a user, and DigitalOcean's key has to reach it,
since `digital-ocean-config.nix` puts it on root alone. A new image means a
build, an upload to R2 and an import, which the reproduction steps below already
cost about ten minutes.

Worth keeping for whoever does it: `useradd` warned that `/bin/bash` is missing
on the guest. NixOS puts bash in the store rather than at that path, so a user
declared in the module needs its shell named properly instead of inheriting the
default.

The droplet was destroyed, and the destruction verified twice and then by a
direct fetch returning 404.

## The account that fixed it, on 2026-08-15

The image gained an unprivileged `worker`, and the run that had died at its
first instruction ran to the end.

Image `241283645`, `nixos-worker-wheel-25.11.20260706.cd648d6`, 2.62 GB in
sfo3. Droplet `592703149` at `164.92.102.77` answered as `worker` ten seconds
after reporting active, which is the first thing worth having: DigitalOcean
writes the account's keys to root and knows nothing about any other user, so a
connection as `worker` means the module's own unit found the metadata and
installed from it.

```
user=worker uid=1000 groups=users wheel
home=/home/worker shell=/run/current-system/sw/bin/bash
sudo without a password: yes
nix trusted-user: trusted-users = root @wheel
```

The shell is a store path rather than the `/bin/bash` a default implies, which
is the warning `useradd` gave when this was tried by hand and the reason the
module names `pkgs.bashInteractive`. The wheel membership, the passwordless
sudo and the trusted-user right are there because a worker is the containment
and the account inside it is not: a session that wrecks its guest costs a
droplet. Lima's guest has had all three since nixos-lima set it up, and a task
that works on one worker has to work on the other.

Then `spike-sandbox --label spk13-02`, the same task as before:

```
>>> spk13-02 finished after 74s with exit code 0
>>> Ledger row appended to spikes/spk13/ledger.jsonl
>>> 1 commit(s) on 'spike/spk13-02'
```

```json
{"label":"spk13-02","worker":"digitalocean:164.92.102.77",
 "branch":"spike/spk13-02","started_at":"2026-08-15T23:04:05Z",
 "ended_at":"2026-08-15T23:05:20Z","ending":"RunFinished","exit_code":0,
 "commits":1,"detail":null}
```

The branch carries `2cc5eb8 spike: evidence file`, adding `spk13-evidence.txt`
containing the word `dispatched`. Three turns on sonnet. That is a session
dispatched to a machine that is not this laptop, doing what it was asked, and
its work arriving back here — the thing `bar-y282` was opened to find out about.

The droplet was destroyed, and the destruction verified twice and then by a
direct fetch returning 404.

## The droplet the wrapper makes for itself, on 2026-08-15

Every droplet up to here was created by hand and destroyed by hand, which is
three commands the operator has to remember at the two moments they are least
likely to — before a run they are impatient to start, and after one that
already told them what they wanted to know. A droplet nobody destroys bills at
$0.0179 an hour until somebody notices, and noticing is the whole failure mode
SPK11 exists to catch.

The wrapper now creates one for the run and destroys it on the way out. It
destroys only what it created: `SANDBOX_DROPLET_IP` still points it at a droplet
the operator made, and that one it neither creates nor removes. Creating needs
`SANDBOX_DROPLET_IMAGE` and `SANDBOX_DROPLET_SSH_KEYS`, and neither gets a
default, because the wrong image runs a session on a machine that is not a
worker and a droplet without a key can only be destroyed.

Three runs, four droplets.

| Droplet | What it was for | End |
|---------|-----------------|-----|
| 592712185 | `--warm`, before warming was refused for a created droplet | destroyed by hand |
| 592712467 | `spk13-03`, create → session → destroy | destroyed by the wrapper, 1m56s after it started |
| 592714806 | a leftover, made by hand to stand in for a killed wrapper | destroyed by `--reset` |
| 592714906 | `spk13-04`, created after that reset | destroyed by the wrapper, 1m59s after it started |

`spk13-04` is the one worth reading, because it exercised the whole of it:

```
>>> Destroying droplet 592714806, left running under 'barbarosa-worker-spk13-04'
>>> Creating droplet 'barbarosa-worker-spk13-04' (s-1vcpu-2gb in sfo3)
>>> Droplet 592714906 is up at 137.184.11.224
>>> Worker ready after 21s
>>> spk13-04 finished after 64s with exit code 0
>>> 1 commit(s) on 'spike/spk13-04'
>>> Destroying droplet 592714906
```

```json
{"label":"spk13-04","worker":"digitalocean:592714906",
 "branch":"spike/spk13-04","started_at":"2026-08-16T00:37:25Z",
 "ended_at":"2026-08-16T00:38:30Z","ending":"RunFinished","exit_code":0,
 "commits":1,"detail":null}
```

The `worker` field is a droplet id rather than an address, and that is the
change it records. DigitalOcean recycles addresses between droplets, so two
machines weeks apart were reading as one worker in the account — the instrument
every other guard is read with was quietly conflating them.

Two decisions came out of the runs rather than out of the design. A droplet left
under a run's name cannot be told from the one about to be created, because
DigitalOcean allows duplicate names; adopting the older one would drive and then
destroy the wrong machine and leave the new one billing. So a leftover stops the
run, and `--reset` is what removes it — which is the reading of that flag that
makes it useful here, since the only thing that can break its promise on a
created droplet is a machine an earlier run left running. And `--warm` and
`--attach` are refused outright for a droplet the wrapper would create: both
need a worker that outlives one run, and creating one to answer either bills for
a machine that cannot do what was asked. `spike-batch` warms every label before
running any of them, so without that refusal a batch of N under this provider
would have created N droplets, handed them all over, and then failed every run.

Both droplets that a wrapper created were gone at the end of their run, verified
by a listing that returned nothing under the tag and by direct fetches returning
404.

## The droplet proves who it is, on 2026-08-15

Everything above ran over a connection that verified nothing. `spike-sandbox`
connected with `StrictHostKeyChecking=no` and `UserKnownHostsFile=/dev/null`,
and that connection carries the subscription token and the push credential. The
wrapper knew the droplet had let it in. It did not know the droplet was the one
it had created.

That was not laziness. A machine generates its host key on first boot, and
DigitalOcean gives the creator no way to learn it — there is no console-output
API to read a fingerprint from, and the only channel to the droplet is the
connection the key would be verifying. Trust on first use was the whole of what
was available.

Creating the droplet from a script changes what is available, because the
creator can choose the key instead of discovering it. The wrapper now generates
an ed25519 keypair per run, passes the private half in the droplet's user-data,
writes the public half into a `known_hosts` for that run alone, and connects
with `StrictHostKeyChecking=yes` and `HostKeyAlgorithms=ssh-ed25519`. The image
carries one host key of one type, so there is no second key for sshd to offer
instead. `git` gets the same options, which matters more than it sounds: the
seeding push and the branch fetch are the two largest transfers of a run.

### The unit lost a race it had no ordering against

The first image, `241333307`, failed every connection. Droplet `592742345`
presented `SHA256:0OOCWBI1o/DUA08jj5KhFniTXGjtytRXl70rOpvB5uI` where
`SHA256:NHuhdy+X1jxXLipccxheE5HkIZKnicbyywryuHk+ft4` had been injected, and the
journal on the machine says why:

```
sshd-keygen.service                     inactive (dead) since 03:41:48
digitalocean-worker-host-key.service    condition unmet at 03:41:55
  └─ ConditionPathExists=!/etc/ssh/ssh_host_ed25519_key was not met
```

The unit was ordered `Before=sshd.service`. So is `sshd-keygen.service`, and
nothing ordered the two against each other. That race is not close: `sshd-keygen`
runs a local `ssh-keygen` with no dependencies at all, while this unit waits on
`digitalocean-metadata.service` to fetch over the network first. It loses by
seven seconds, every time.

What makes it worth writing down is the shape of the failure rather than the
race. The `ConditionPathExists` guard exists so a reboot does not overwrite the
key — and it turned the lost race into a *skip*. Systemd recorded the unit as
satisfied, `Before=sshd.service` was met, sshd came up serving a key nobody had
chosen, and nothing in the journal said a key had been rejected. From the
laptop it looked like a droplet that would not answer: the probe failed for the
full timeout and the run died having created and destroyed a machine without
using it.

Adding `sshd-keygen.service` to the `Before` list is the fix. Ordering is all
that is needed, because `sshd-keygen` re-checks the file inside its own script,
so a droplet whose user-data carries no key still gets one and the image stays
usable when created by hand.

Two things were settled on the failing droplet rather than reasoned about. The
user-data arrived intact — `jq -r '.user_data | fromjson | .ssh_host_ed25519_key'`
returned the key on the machine — so the JSON round trip was never the problem.
And sshd serves a host key with no `.pub` file beside it: moving the file away
and restarting sshd changed nothing, which removed a second file from the unit
and with it a second way to fail silently.

### The run

Image `241333869`, `nixos-worker-hostkey2-25.11.20260706.cd648d6`. Droplet
`592745701` at `64.23.164.70`, `spk13-05`:

```
>>> Droplet 592745701 is up at 64.23.164.70
>>> Worker ready after 16s
>>> spk13-05 finished after 74s with exit code 0
>>> 1 commit(s) on 'spike/spk13-05'
>>> Destroying droplet 592745701
```

```json
{"label":"spk13-05","worker":"digitalocean:592745701",
 "branch":"spike/spk13-05","started_at":"2026-08-16T04:06:43Z",
 "ended_at":"2026-08-16T04:07:58Z","ending":"RunFinished","exit_code":0,
 "commits":1,"detail":null}
```

Connecting at all is the proof. Under `StrictHostKeyChecking=yes` a key that
does not match refuses the connection, which is exactly what the first image
did for ten minutes. Every connection of this run — the probe, the seeding push,
the launch carrying both secrets, each poll, the capture, the branch fetch — was
checked against a key generated on this laptop two minutes earlier. The droplet
was destroyed and the destruction confirmed by a fetch returning 404, and no key
material was left in `/tmp`.

### What the tests could not tell us

The suite was green at 125 assertions while the image could not boot into a
usable state. It stubs `ssh` and `doctl` and never builds a machine, so the half
of this change that lives in a NixOS module has no coverage at all — and the
defect was entirely in that half.

That is a real gap rather than an oversight to apologise for: `nixosTest` would
close it, and nothing in this repository builds one yet. Until it does, the
image half is proven on a droplet or not at all. The assertions added here pin
what the wrapper sends — that the key in the user-data and the key in
`known_hosts` are the same key, that `git` is held to the pin as well as the
shell, and that the private key reaches `doctl` as a path and never as a value.

## The laptop stops being needed, on 2026-08-16

Everything above was started by hand and watched by an awake machine. The
wrapper created the worker, launched the session, polled for it, fetched the
branch and destroyed the droplet, and every one of those steps ran on the
laptop. Close the lid and the run dies — not because the worker cannot survive
it, which `setsid` already settled, but because nothing is left to notice the
worker finishing.

`spike-dispatch` moves the whole loop onto a droplet of its own. It creates an
orchestrator, pushes the repository to it, builds `spike-orchestrate` there,
starts it detached, and waits until that process says it has begun. Then it
returns, and the laptop is finished. The orchestrator creates the worker, runs
the job, brings the branch back, pushes the branch and the account row to the
target repository, deletes its worker's key from the DigitalOcean account, and
deletes itself.

### One job per orchestrator, which was the second answer

The first version kept an orchestrator warm between jobs. It held a queue on a
tmpfs, took one job at a time, and deleted itself once the queue had been empty
long enough. The idea was to save the minute a droplet takes to boot when a
second job arrives while the first is running.

`code-critic` found eight critical defects in it, and six were consequences of
the reuse alone: two dispatches racing to create one droplet and leaving the
loser billing under a name nobody held a key for; a second job running
`git checkout` in the clone the first was still using; a re-dispatched label
dying on a branch that already existed, on a machine that then deleted itself
with the only log; a "this droplet is going" flag that nothing ever cleared; a
tmpfs filling with captures until the queue could not be written; and liveness
by pid, which any recycled pid answers.

Two decisions already written down had been missed, and they matter more than
the defect count. `docs/developer/job-model-decisions.md` rejects queueing
outright — it brings ordering, starvation, and a promise about when a job will
run that this cannot keep — and puts admission control over a pool of workers in
its place. The same document says a pooled worker is faster because its object
store is warm. The machine worth keeping warm is the worker, not the thing in
front of it. The queue was reusing the wrong machine to solve a problem release
one does not have, since release one runs one ticket.

Cutting it removed about two hundred lines and every one of those six defects.
`bar-j6uh` records what the attempt found, so the backlog work starts from it
rather than from scratch.

### Four defects, and none of them visible to the suite

The suites were green at 238 assertions through every one of these. They stub
`ssh` and `doctl`, so nothing they can see involves two machines.

**The orchestrator compiled Lima from source.** `spike-orchestrate` depends on
`spike-sandbox`, which carries `lima` and `qemu` for the provider that boots a
VM on a laptop. `nix/lib/lima.nix` overrides the package, so the result is not
in the binary cache. On a droplet that is a from-source Go build before the
first job can start, and the first dispatch was still building ten minutes in
with `lima-full-2.0.3.drv` in its log. The provider is now chosen when the
package is built: the droplet's `spike-sandbox` has no Lima in it, and refuses
`SANDBOX_PROVIDER=lima` rather than failing on an unset variable. The closure
went from 2.3 GiB to 426 MiB, and everything left substitutes.

**The secrets never reached the detached process.** I had the orchestrator read
its three credentials from stdin, the way `spike-sandbox`'s guest reads its two.
That is not what `spike-sandbox` does. A background job in a non-interactive
shell has its stdin redirected from `/dev/null` before any explicit redirection,
so a detached reader gets EOF and never sees what was piped to the connection
that started it. `IFS= read -r … || return 1` then returns 1 with nothing
printed, and `errexit` ends the script — the droplet died with an empty log and
exit status 1, and the dispatch could only report that the job never started.

Two probes on a live droplet settled it: one detached exactly as the dispatcher
did, one with stdin from `/dev/null`, both reading three lines. Both got EOF.
The shell on the far side now reads the three lines and exports them, which is
what `sandbox_launch_spike` has always done and why it never had this bug.

**The job ran outside the repository.** `spike-sandbox` takes the project from
`git rev-parse --show-toplevel` rather than from an argument. The orchestrator's
runner is detached from a shell sitting in the account's home, which is not a
repository, so the run died before it reached a worker. That failure is the one
worth keeping: the harness recorded `RunNeverStarted`, pushed the row to GitHub,
removed its worker key and deleted its droplet, all without the laptop.

**The branch did not come back.** Run `spk13-08` finished with exit code 0 and
recorded `commits: null`. The fetch that brings a session's branch back is
serialized through a lock file under the state directory, and the redirection
that opens it fails the whole subshell when that directory does not exist. Only
the Lima path had ever created it, so every laptop that had booted a Lima worker
had one already. A droplet has no such history.

The account was right about it. `commits` is null rather than zero because the
row distinguishes "the branch never came back" from "it came back empty", and it
said the first. Nobody was reading it, which is the part to fix in a person
rather than in the code.

### A droplet can delete itself

Nothing had tested this, and the whole shape depends on it. Droplet `592838139`
answered its own id from `http://169.254.169.254/metadata/v1/id`, matching what
`doctl` reported; `DELETE /v2/droplets/592838139` returned 204 with the
connection alive long enough to print it; the droplet stopped being listed four
seconds later.

`/run/do-metadata/v1.json` holds the same id and is readable by root alone,
correctly — it also carries the user-data, which is where the machine's ssh host
key arrives. So the metadata service over HTTP is the only way an unprivileged
account can ask, and `curl` is on the image while `doctl` is not.

The id is checked against `^[0-9]+$` before it is used. A machine that deleted
by whatever a captive portal or an error page returned would be deleting some
other droplet on the same account, and the token it holds reaches all of them.
That token goes to `curl` in a config file on stdin rather than a `-H` argument,
because a command line is readable by anything else on the machine and this is
the credential that can bill without limit.

### What the laptop keeps, and for how long

One dispatch died holding the only copy of its orchestrator's host key. The
droplet was still running, still findable by tag, still reachable with the
operator's own key — and impossible to verify, so the only safe thing left was
to destroy it without looking at it. The key now lives under
`$XDG_STATE_HOME/barbarosa/dispatch/<droplet name>/` for as long as the droplet
does, and `--collect` removes the directories whose droplet has gone. The
dispatch prints the `ssh` command that uses it at the moment the orchestrator
answers, which is the last point at which it can offer a way back.

### The run, and where each timestamp comes from

`spk13-09`, on orchestrator `592866057` and worker `592866327`.

```
19:28:25Z  spike-dispatch starts
19:28:54Z  the orchestrator answers, and its key is pinned
           the repository is pushed to it, spike-orchestrate is built there
19:30:31Z  >>> 'spk13-09' is running. The laptop is done.        (126s)
19:31:22Z  the run starts                        account started_at
19:32:55Z  the run ends, exit code 0             account ended_at
19:33:08Z  the orchestrator has deleted itself
```

```json
{"label":"spk13-09","worker":"digitalocean:592866327",
 "branch":"spike/spk13-09","started_at":"2026-08-16T19:31:22Z",
 "ended_at":"2026-08-16T19:32:55Z","ending":"RunFinished","exit_code":0,
 "commits":1,"detail":null}
```

The gap between the third line and the fourth is the whole point. The dispatch
returned at 19:30:31 and the run began 51 seconds later, on a worker the laptop
never touched, created by a machine the laptop had already stopped watching.
`started_at` is stamped by the orchestrator rather than by this laptop, which is
what makes it evidence rather than a claim.

What came back is on the target repository and nowhere else, because both
machines were gone by the time anyone looked:

```
$ git show refs/barbarosa/work/spk13-09:spk13-lid-evidence.txt
dispatched
Sun Aug 16 07:32:38 PM UTC 2026
```

That timestamp is the worker's own, written by the session while it ran. It sits
between `started_at` and `ended_at`, which is the only cross-check available
that the account describes the run it claims to.

Five dispatches, seven droplets, all destroyed, and no ssh key left on the
account.

## The lid, on 2026-08-18

Run `spk13-10`, on orchestrator `593173806` and worker `593174142`. The
dispatch ran from this laptop, the operator closed the lid when it printed that
the laptop was done, and the laptop stayed shut until the following afternoon.

Four clocks agree, and only one of them is this laptop's. `systemd-logind`
records the lid and the suspend. DigitalOcean's
action log records when each droplet was created and destroyed. The account row
carries the orchestrator's clock, and the committed file carries the worker's.

```
04:03:44  the orchestrator droplet is created         DigitalOcean
04:04:18  it is ready                                 DigitalOcean
04:05:48  the orchestrator creates its worker         DigitalOcean
04:06:09  the worker is ready                         DigitalOcean
04:06:11  the lid closes                              systemd-logind
04:06:13  the laptop begins to suspend                systemd-sleep
04:06:35  the job starts                              account started_at
04:07:55  the session writes the time it sees         the committed file
04:08:00  the commit                                  git author date
04:08:07  the job ends, exit code 0                   account ended_at
04:08:08  the worker is destroyed                     DigitalOcean
04:08:13  the orchestrator destroys itself            DigitalOcean
04:08:26  both are gone                               DigitalOcean
13:27:46  the lid opens                               systemd-logind
```

```json
{"label":"spk13-10","worker":"digitalocean:593174142",
 "branch":"spike/spk13-10","started_at":"2026-08-18T04:06:35Z",
 "ended_at":"2026-08-18T04:08:07Z","ending":"RunFinished","exit_code":0,
 "commits":1,"detail":null}
```

The job began 22 seconds after the laptop started suspending. Everything below
that line in the table happened with the lid shut: the session, its commit, the
branch and the account row reaching GitHub, and both machines deleting
themselves. The laptop was not opened again for nine hours and twenty-one
minutes, and by then the result was in the target repository and nowhere else.

Two details are worth recording rather than smoothing over.

The worker droplet was created two seconds before the lid closed. The definition
of done asks for the *job's* start time to fall after the lid, and it asks that
deliberately: a worker already survives a closed connection under `setsid`, so a
job that started early would prove nothing. A machine that existed early proves
nothing either way, and the job started 24 seconds after the lid.

The operator had about 50 seconds and used 26. Nobody recorded when
`spike-dispatch` returned, so that figure is inferred: the orchestrator writes
its marker before it creates a worker, and the worker's creation is stamped
04:05:48, which puts the return a few seconds either side of 04:05:45. The run
started at 04:06:35, which is the same gap `spk13-09` measured directly.

That gap is how long a person has to close a laptop, and it exists because the
orchestrator still has to create a worker and wait for it to answer. Anything
that shortens it, such as a warm worker, makes this test harder to perform by
hand, and would want a way to hold the job until a signal arrives.

Between them the two droplets billed for under five minutes, which is about a
fifth of a cent at $0.0179 an hour. Nothing was left running, and the account
holds no ssh key either machine used.

## What this settles, and what it does not

Settled by the boot run: the image boots, the toolchain is present, the disk
resizes, the SSH key arrives, a headless session runs, `setsid` detachment
survives, and the subscription token stays off argv and disk on DigitalOcean as
it does on Lima.

Settled by the transport run: the wrapper can drive a droplet. The project
reaches one over SSH, a branch comes back from it, a capture comes back with
it, the guest's credential helper holds the push token by name rather than by
value, and concurrent labels do not share a path on the machine.

Settled by the dispatch run: the wrapper launches a detached job on a droplet,
survives the connections it polls over, collects the capture, and writes an
account row carrying the worker, the branch, the start, the ending and the exit
code.

Settled by the account run: a session dispatched to a droplet does the work and
the work comes back. The image carries an unprivileged account with the reach
Lima's guest has, the wrapper reaches it, and the account records a run that
finished with a commit on its branch.

Settled by the lifecycle runs: no step of a run is done by hand any more. The
wrapper creates the droplet, waits for it to answer, runs on it, destroys it,
and clears one an earlier run left behind. The account names the droplet by id
rather than by an address DigitalOcean will reuse.

Settled by the host-key run: the machine that answers is the machine that was
created. Both secrets now cross a connection checked against a key this laptop
generated, and so does the repository.

Settled by the dispatcher runs: the thing that hands a job to a worker runs on a
droplet. `spike-dispatch` returns once the orchestrator has started, and every
step after that — creating the worker, waiting out the session, fetching the
branch, pushing branch and account to GitHub, destroying both machines — happens
without this laptop. The account's `started_at` is the orchestrator's clock, 51
seconds after the dispatch returned.

Settled by the lid run: a job ran on machines that were awake while the laptop
was not. `spk13-10` started 22 seconds after this laptop began to suspend,
finished, pushed its branch and its account row to GitHub, and deleted both
droplets, over a lid that stayed shut for nine hours. That is A17 answered and
RSK4 closed, and it is the last thing SPK13 was opened to establish.

Settled by the same runs: the push credential works against GitHub from a
droplet, into a namespace two rulesets cover. That was the third item on the old
list, and it is closed by `barbarosa/work/spk13-09` and
`barbarosa/account/spk13-09` existing at all.

Not settled:

- **A worker orphaned by an orchestrator that was killed.** The orchestrator
  destroys its worker on the way out, and an orchestrator destroyed by hand
  takes that with it. `--collect` reports droplets under both tags rather than
  reaping them, because one of them may be a run still going.
- **The build on the droplet costs about ninety seconds** of every dispatch,
  substituting 426 MiB and building three shell packages on one core. Baking
  `spike-orchestrate` into the image would remove it, at the price of a new
  image and a repeat of the boot proof.

## Reproducing it

```
nix build .#worker-do-image

EP="https://$(cat ~/.config/barbarosa/r2.account.id).r2.cloudflarestorage.com"
aws s3 cp result/*.qcow2.gz s3://barbarosa-images/<name>.qcow2.gz --endpoint-url "$EP"
URL=$(aws s3 presign s3://barbarosa-images/<name>.qcow2.gz \
        --endpoint-url "$EP" --expires-in 7200)

doctl compute image create <name> --image-url "$URL" --region sfo3
# import takes ~9 minutes from R2; poll until status is `available`
```

Making a droplet from that image is no longer part of this. The wrapper does it,
given the image id and a key:

```
export SANDBOX_PROVIDER=digitalocean
export SANDBOX_DROPLET_IMAGE=<image-id>
export SANDBOX_DROPLET_SSH_KEYS=<fingerprint>
spike-sandbox --label <label> --task-file <path> --model sonnet \
  --permission-mode bypassPermissions --max-budget-usd 1
```

That still runs the wrapper here. To run it on a droplet instead, and stop
needing this machine:

```
export DIGITALOCEAN_ACCESS_TOKEN="$(cat /run/agenix/do.key)"
export CLAUDE_CODE_OAUTH_TOKEN="$(cat ~/.config/barbarosa/oauth.token)"
export BARBAROSA_ORCHESTRATOR_IMAGE=<image-id>
export BARBAROSA_ORCHESTRATOR_SSH_KEYS=<fingerprint>
export BARBAROSA_TARGET_REPO=https://github.com/roman/barbarosa-spike-target.git
export BARBAROSA_PUSH_TOKEN="$(nix run .#spike-push-token -- \
  --app-id "$(cat ~/.config/barbarosa/app.id)" \
  --private-key ~/.config/barbarosa/app.pem \
  --repo roman/barbarosa-spike-target)"

nix run .#spike-dispatch -- --label <label> --task-file <path> \
  --model sonnet --permission-mode bypassPermissions --max-budget-usd 1

# later, from anywhere
nix run .#spike-dispatch -- --collect
```

`DIGITALOCEAN_ACCESS_TOKEN` has to be the value, not the wrapper that supplies
it: the orchestrator needs the token itself, and a wrapper cannot travel to a
droplet. The push token expires in an hour, so mint it per dispatch. The target
repository needs the two rulesets from
[spk6-push-credential.md](spk6-push-credential.md), or a `contents:write` token
has the full range on it.

Two things that cost time. `doctl compute image create` takes no `--format`, so
the id has to be read from `image list-user` afterwards rather than captured
from the create. And the flake carries no `awscli`; `nix shell nixpkgs#awscli2`
supplies one, and `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` in the
environment keep the secrets out of argv just as the credentials file below
does.

The R2 credentials live in `~/.config/barbarosa/r2.account.id`,
`r2.access.key` and `r2.secret.key`. They arrived world-readable and were
tightened to `600` to match `app.pem` and `oauth.token` beside them. `awscli`
takes them through a credentials file rather than flags, because a secret in
argv is the exposure `spike-audit.sh` exists to detect and it would be strange
to introduce it here.

The droplet is created from the **image id**, not from the URL. R2 is build-time
staging and nothing reaches back to it at run time, so the bucket could be
emptied after each import without breaking anything.
