# SPK13 — a run on machines that are not the laptop

**Status:** closed · A17 answered and RSK4 shut by the lid run on 2026-08-18 · runs 2026-08-12 to 2026-08-18
**Image:** `nixos-worker-hostkey2-25.11.20260706.cd648d6`, DO image id 241333869, sfo3
**Droplets:** `s-1vcpu-2gb` in sfo3. Every one created was destroyed, and each
destruction confirmed by a listing under the tag and by a direct fetch returning
404 — a listing taken immediately after a delete has lied here before.

SPK13 asked where the dispatcher lives. That was too narrow: a worker was a Lima
VM on the laptop, so moving the dispatcher alone would have left the run dying
exactly as before for a different reason. The question became what has to stay
awake for a run to happen, and the answer is that nothing on the laptop does.

Eight runs across seven days settled it. This page keeps what each one
established and drops the order they happened in.

## What it settled

| Claim | Established by |
|---|---|
| The image boots on DigitalOcean, resizes its disk, takes its SSH key from metadata, and runs a headless session | [the machine](#the-machine) |
| The subscription token stays off argv and off disk on a droplet as it does on Lima | [the audit](#the-audit) |
| A session can act on a repository, which needs an unprivileged account | [the machine](#the-machine) |
| The machine that answers is the machine that was created | [the host key](#the-host-key) |
| The wrapper drives a droplet end to end and accounts for the run | [the wrapper](#the-wrapper) |
| The wrapper creates and destroys its own worker, and names it by an id that cannot be recycled | [the wrapper](#the-wrapper) |
| The push credential reaches GitHub from a droplet, into a namespace two rulesets cover | [the dispatcher](#the-dispatcher) |
| A job runs, reports and cleans up with no laptop awake | [the lid](#the-lid) |

## The lid

Run `spk13-10`, on orchestrator `593173806` and worker `593174142`. The dispatch
ran from the laptop, the operator closed the lid when it printed that the laptop
was done, and the laptop stayed shut until the following afternoon.

Four clocks agree, and only one is the laptop's. `systemd-logind` records the lid
and the suspend, DigitalOcean's action log records both droplet lifetimes, the
account row carries the orchestrator's clock, and the committed file carries the
worker's.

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
that line happened with the lid shut: the session, its commit, the branch and
the account row reaching GitHub, and both machines deleting themselves. The
laptop was not opened for nine hours and twenty-one minutes, and by then the
result was in the target repository and nowhere else.

Two details recorded rather than smoothed over. The worker droplet was created
two seconds before the lid closed; the definition of done asks for the *job's*
start time to fall after the lid, which it does by 24 seconds, and it asks that
deliberately because a worker already survives a closed connection under
`setsid`. And the operator had about 50 seconds between the dispatch returning
and the run starting, and used 26 — a gap that exists because the orchestrator
still has to create a worker and wait for it to answer. Anything that shortens
it wants a way to hold the job until a signal arrives.

## The machine

`nix build .#worker-do-image` produces a gzipped qcow2 with `claude-code` in its
closure. DigitalOcean imports a custom image only from a URL, so the file has to
be reachable for the few minutes the import takes.

**The image cannot be hosted openly.** `claude-code` is unfree, so an image with
it in the closure cannot go on a public release or a public-read bucket without
redistributing a proprietary package. A presigned URL is a different thing —
unlisted, expiring, fetched once — which is why this ended on object storage.
It lives on Cloudflare R2. DigitalOcean Spaces imported faster (252s against
553s) and was retired for the cost reason below.

`s3cmd` is the wrong tool here twice over: `signurl` emits an `http://` URL even
under `use_https`, and R2 requires SigV4 while `s3cmd` folds Cloudflare's
`cf-ray` header into the signature. `awscli` avoids the whole class.

Both the object and the image carry the full revision rather than a series name,
because `nixos-2505` gives no way to tell two 25.05 builds apart.

**Booting.** The droplet reached `active` 30 seconds after the create call and
accepted SSH 44 seconds later, so a cold worker is reachable about 74 seconds
from nothing. The root filesystem had already grown from the image's 7 GB to the
droplet's 50 GB, and the SSH key arrived from the metadata service. Both come
from `digital-ocean-config.nix` and neither had been observed working.

```
NixOS 25.11 (Xantusia), kernel 6.12.93
claude 2.1.140 · git 2.51.2 · jq 1.8.1 · ripgrep 15.1.0 · nix 2.31.5
```

**Sessions cannot run as root.** Claude Code refuses
`--dangerously-skip-permissions` when the user is root, `bypassPermissions` maps
onto that flag, and DigitalOcean's metadata service installs SSH keys for root
and nobody else. Run `spk13-01` died at its first instruction with exit 1, no
duration and no cost, having drawn nothing from the allowance. The image gained
an unprivileged `worker` account in `wheel`, with passwordless sudo, Nix
trusted-user rights, and its shell named as a store path rather than the
`/bin/bash` a default implies. What that account carries and why it matches
Lima's guest is in [worker.md](../developer/worker.md).

### The audit

A8 says the subscription credential stays out of argv and off disk. That had
been established on Lima and nowhere else, and a guest with a different kernel,
init and filesystem layout makes it a claim again.

`spike-audit.sh` ran inside the guest while three `claude` processes held the
token:

```
{"argv_hits":0,"environ_hits":3,"disk_hits":0,
 "searched_roots":["/home","/root","/tmp","/var/tmp","/etc"],
 "argv_processes":[],"environ_processes":["bash",".claude-wrapped","bash"],
 "disk_paths":[]}
```

Identical to the Lima result. `environ_hits` is non-zero because the environment
is the channel the token is delivered through. A sweep for `sk-ant-` after the
run found nothing, and the guest wrote no credentials file.

The session that ran during the audit was detached under `setsid` and finished
on its own, which is what lets a job outlive the connection that started it.

### The host key

Every run before `spk13-05` connected with `StrictHostKeyChecking=no` over a
channel carrying both of the run's secrets. The wrapper knew the droplet had let
it in. It did not know the droplet was the one it had created.

That was not laziness — a machine generates its host key on first boot, and
DigitalOcean gives the creator no way to learn it. Creating the droplet from a
script changes what is available: the creator can choose the key instead of
discovering it. The wrapper now generates an ed25519 keypair per run, passes the
private half in user-data, writes the public half into a `known_hosts` for that
run alone, and holds both `ssh` and `git` to it.

**The first image failed every connection, and the failure shape is the lesson.**
The unit installing the key was ordered `Before=sshd.service`. So is
`sshd-keygen.service`, and neither declared an ordering against the other.
`sshd-keygen` runs a local `ssh-keygen` with no dependencies while this unit
waits on the metadata service to fetch over the network, so it loses by seven
seconds every time.

```
sshd-keygen.service                     inactive (dead) since 03:41:48
digitalocean-worker-host-key.service    condition unmet at 03:41:55
  └─ ConditionPathExists=!/etc/ssh/ssh_host_ed25519_key was not met
```

The `ConditionPathExists` guard exists so a reboot does not overwrite the key,
and it turned the lost race into a *skip*. Systemd recorded the unit as
satisfied, sshd came up serving a key nobody had chosen, and the journal said
nothing about a rejected key. From the laptop it looked like a droplet that
would not answer. Adding `sshd-keygen.service` to the `Before` list is the whole
fix; `sshd-keygen` re-checks the file inside its own script, so an image created
by hand still gets a key.

Two things settled on the failing droplet rather than reasoned about: the
user-data arrived intact, so the JSON round trip was never the problem, and sshd
serves a host key with no `.pub` beside it, which removed a second file from the
unit and a second way to fail silently.

## The wrapper

`sandbox-lib.sh` was built on `limactl shell` and `lima-$INSTANCE` git remotes.
It now reaches a worker through a provider seam, and a transport run drove the
DigitalOcean half of it against a real droplet rather than against the suite's
stubs: the reachability probe, the seeding push, the guest clone and branch, the
capture tarred back, and a commit made on the worker returning on its branch.

Per-label guest paths were confirmed on the machine rather than inferred, which
matters because a droplet is shared between labels while a Lima VM is not.

**The push credential holds its shape.** The helper the guest was given reads
`password=$BARBAROSA_PUSH_TOKEN` — the name, unexpanded — and a search of
`.git/config` found no credential. That was the half of A8 that had been
Lima-only.

**The wrapper creates its own worker and destroys it.** It destroys only what it
created; `SANDBOX_DROPLET_IP` still points at an operator's droplet, which it
neither creates nor removes. Two decisions came out of the runs rather than the
design. A droplet left under a run's name cannot be told from the one about to be
created, because DigitalOcean allows duplicate names — so a leftover stops the
run and `--reset` removes it. And `--warm` and `--attach` are refused for a
droplet the wrapper would create, because both need a worker outliving one run;
without that refusal a batch of N would have created N droplets, handed them all
over, and failed every run.

**A run is accounted against the droplet id rather than the address.**
DigitalOcean recycles addresses, so two machines weeks apart were reading as one
worker in the account — the instrument every other guard is read with was
quietly conflating them.

## The dispatcher

`spike-dispatch` moves the whole loop onto a droplet of its own. It creates an
orchestrator, pushes the repository to it, builds `spike-orchestrate` there,
starts it detached, and waits until that process says it has begun. Then it
returns. The orchestrator creates the worker, runs the job, brings the branch
back, pushes the branch and the account row to the target repository, deletes
its worker's key from the DigitalOcean account, and deletes itself.

**A droplet can delete itself**, which the whole shape depends on and nothing
had tested. A droplet answered its own id from
`http://169.254.169.254/metadata/v1/id`, `DELETE /v2/droplets/<id>` returned 204
with the connection alive long enough to print it, and the droplet stopped being
listed four seconds later. The id is checked against `^[0-9]+$` first: a machine
deleting by whatever a captive portal returned would be deleting some other
droplet on the same account, and the token it holds reaches all of them.
`/run/do-metadata/v1.json` holds the same id and is root-only, correctly, since
it also carries the user-data where the host key arrives.

**Reuse was built and cut.** The first version kept an orchestrator warm with a
queue on a tmpfs and an idle timer. A review found eight criticals and six were
consequences of the reuse alone. `job-model.md` had already rejected
queueing in favour of admission control over a pool of *workers*, and a pooled
worker is the machine worth keeping warm because its object store is hot.
Cutting it removed about 200 lines and every one of those races.
[bar-j6uh](../../.tickets/bar-j6uh.md) carries what the attempt found.

**What the laptop keeps.** One dispatch died holding the only copy of its
orchestrator's host key, leaving a droplet that was running, findable by tag,
reachable with the operator's own key, and impossible to verify — so the only
safe recourse was to destroy it without looking at it. The key now lives under
`$XDG_STATE_HOME/barbarosa/dispatch/<droplet name>/` for as long as the droplet
does, and `--collect` removes the directories whose droplet has gone.

## The runs

| Run | What it established | Ending |
|---|---|---|
| boot proof | image boots, toolchain present, disk resized, key from metadata, audit clean | — |
| `seam-proof` | the wrapper drives a droplet; a commit comes back | — |
| `spk13-01` | sessions cannot run as root | `RunCrashed`, exit 1 |
| `spk13-02` | a session on a droplet does the work and the work comes back | `RunFinished`, 1 commit |
| `spk13-03`, `spk13-04` | the wrapper creates and destroys its own droplet; account names it by id | `RunFinished`, 1 commit |
| `spk13-05` | every connection checked against a key this laptop generated | `RunFinished`, 1 commit |
| `spk13-08` | reported success while its branch stayed on a destroyed worker | `RunFinished`, 0 branch |
| `spk13-09` | the dispatcher runs on a droplet; `started_at` is 51s after the laptop finished | `RunFinished`, 1 commit |
| `spk13-10` | the lid | `RunFinished`, 1 commit |

## Four defects the suite could not see

The suites were green at 238 assertions through all four, and every one lived on
a boundary they stub. This is the single largest entry in
[known-gaps.md](../developer/known-gaps.md), which carries the full list.

- `spike-orchestrate` inherited `lima` and `qemu`, which `nix/lib/lima.nix`
  overrides out of the binary cache, so the first dispatch spent ten minutes
  building both from source on one core. Choosing the provider at build time
  took the closure from 2.3 GiB to 426 MiB.
- The detached orchestrator read its secrets from stdin. A background job in a
  non-interactive shell has stdin redirected from `/dev/null` before any
  explicit redirection, so it read EOF, and a `read` failing under `errexit`
  exits without printing anything. `sandbox_launch_spike` has always had the far
  side read and export the secrets, and never had this bug.
- `spike-sandbox` takes its repository from `git rev-parse --show-toplevel`, and
  the orchestrator's runner starts in the account's home. That failure is the
  one worth keeping: the harness recorded `RunNeverStarted`, pushed the row to
  GitHub, removed its key and deleted its droplet, all without the laptop.
- `spk13-08` reported `RunFinished` with exit code 0 while its branch stayed on
  a worker that was then destroyed. `sandbox_pull_branch` locks on a file under
  a state directory that only the Lima path ever created. Every laptop that had
  booted a Lima worker had that directory already; a droplet has no such
  history.

A second review found that `orchestrate_push_account` built its commit from a
single file, so the tokens, the cost and the window readings that `spike-run`
writes into `runs/<id>/row.json` were deleted with the droplet. Every unattended
run answered none of the questions S1, SPK11 and SPK12 exist to ask, and
reported success while doing it.

## What it cost

The droplets are the cheap half. A worker lived 236 seconds for $0.00117 at
$0.0179 an hour, and the lid run's two droplets billed for under five minutes
between them.

The standing bill was the real finding, and it predates this spike:

| Artifact | Size | Monthly | |
|----------|------|---------|---|
| `nixos-snapshot`, from a droplet that no longer exists | 4.73 GB | $0.28 | deleted |
| `nixos-2505` | 1.72 GB | $0.10 | deleted |
| Spaces subscription, holding 0.5 GB against 250 GiB included | — | $5.00 | deleted |
| `nixos-worker-25.11.20260706.cd648d6` | 2.62 GB | $0.16 | kept |
| Cloudflare R2, 661 MB against a 10 GB free tier | 0.66 GB | $0.00 | kept |

The first two were dated 2025-10-23 and had been billing ever since, tracked by
nothing. RSK2 is written around cloud spend running away *during a run*, and
every dollar DigitalOcean had taken from this project went on idle storage
instead. Cleanup dropped the standing bill from $5.54 to $0.16 a month. Spaces
prorates hourly and deleting the last bucket ends the subscription on its own.

One loose end: the Spaces access key `DO00WHPWVJKK8UZPXRAQ` cannot be confirmed
deleted, because once the last bucket goes the `/v2/spaces/keys` API returns 404
for both list and delete. It has nothing left to authenticate against.

## What it did not settle

- **A worker orphaned by an orchestrator killed by hand.** The orchestrator
  destroys its worker on the way out, and an orchestrator destroyed by hand takes
  that with it. `--collect` reports droplets under both tags rather than reaping
  them, because one of them may be a run still going.
- **The build on the droplet costs about ninety seconds** of every dispatch,
  substituting 426 MiB and building three shell packages on one core. Baking
  `spike-orchestrate` into the image would remove it, at the price of a new image
  and a repeat of the boot proof.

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

`doctl compute image create` takes no `--format`, so the id has to be read from
`image list-user` afterwards. The flake carries no `awscli`; `nix shell
nixpkgs#awscli2` supplies one. The R2 credentials live in
`~/.config/barbarosa/r2.account.id`, `r2.access.key` and `r2.secret.key` at mode
`600`, and `awscli` takes them through a credentials file rather than flags,
because a secret in argv is the exposure `spike-audit.sh` exists to detect.

The droplet is created from the **image id**, not from the URL. R2 is build-time
staging and nothing reaches back to it at run time.

To run the wrapper here, against a droplet it creates:

```
export SANDBOX_PROVIDER=digitalocean
export SANDBOX_DROPLET_IMAGE=<image-id>
export SANDBOX_DROPLET_SSH_KEYS=<fingerprint>
spike-sandbox --label <label> --task-file <path> --model sonnet \
  --permission-mode bypassPermissions --max-budget-usd 1
```

To run it on a droplet instead, and stop needing this machine:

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

`DIGITALOCEAN_ACCESS_TOKEN` has to be the value rather than a wrapper that
supplies one, because a wrapper cannot travel to a droplet. The push token
expires in an hour, so mint it per dispatch. The target repository needs the two
rulesets from [spk06-push-credential.md](spk06-push-credential.md), or a
`contents:write` token has the full range on it.
