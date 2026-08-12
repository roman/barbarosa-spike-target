# SPK13 — the DigitalOcean worker boots

**Status:** worker half proven · run 2026-08-12
**Image:** `nixos-worker-25.11.20260706.cd648d6`, DO image id 240833320, sfo3
**Droplet:** `s-1vcpu-2gb`, id 591794590, alive 236 seconds, destroyed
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

## What this settles, and what it does not

Settled: the image boots, the toolchain is present, the disk resizes, the SSH
key arrives, a headless session runs, `setsid` detachment survives, and the
subscription token stays off argv and disk on DigitalOcean as it does on Lima.

Not settled, and none of it was attempted:

- **The dispatcher.** Nothing ran anywhere but this laptop. A17 is untouched and
  RSK4 is exactly where it was.
- **The lid.** Every command in this run came from an awake laptop over an
  interactive connection.
- **The account.** No row was written. `sandbox-lib.sh` reaches DigitalOcean
  nowhere — it is built on `limactl shell` and `lima-$INSTANCE` git remotes — so
  `bar-bwby` stays in progress.
- **Getting work back.** No branch was fetched and nothing was pushed. The
  transport question `bar-y282` has to answer is untouched.
- **The push credential.** Only the subscription token was delivered and
  audited. A8 covers both, and the second one was not exercised here, so half of
  A8 remains Lima-only.
- **A session that writes.** The runs used `--permission-mode plan`. A real job
  edits files, and nothing here observed one doing so on a droplet.

The last two are the ones most likely to surprise someone reading this as a
broader pass than it was.

## Reproducing it

```
nix build .#worker-do-image

EP="https://$(cat ~/.config/barbarosa/r2.account.id).r2.cloudflarestorage.com"
aws s3 cp result/*.qcow2.gz s3://barbarosa-images/<name>.qcow2.gz --endpoint-url "$EP"
URL=$(aws s3 presign s3://barbarosa-images/<name>.qcow2.gz \
        --endpoint-url "$EP" --expires-in 7200)

doctl compute image create <name> --image-url "$URL" --region sfo3
# import takes ~9 minutes from R2; poll until status is `available`
doctl compute droplet create <name> --image <image-id> --size s-1vcpu-2gb \
  --region sfo3 --ssh-keys <fingerprint> --wait
```

The R2 credentials live in `~/.config/barbarosa/r2.account.id`,
`r2.access.key` and `r2.secret.key`. They arrived world-readable and were
tightened to `600` to match `app.pem` and `oauth.token` beside them. `awscli`
takes them through a credentials file rather than flags, because a secret in
argv is the exposure `spike-audit.sh` exists to detect and it would be strange
to introduce it here.

The droplet is created from the **image id**, not from the URL. R2 is build-time
staging and nothing reaches back to it at run time, so the bucket could be
emptied after each import without breaking anything.
