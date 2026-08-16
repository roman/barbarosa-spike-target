# The push credential

**Status:** minting built · A8 and A9 answered against GitHub in SPK6 · delivered
into a worker and pushed from one · 2026-08-16

A worker has to push its results somewhere, and that means handing an
unsupervised session write access to repositories. The credential it gets is a
GitHub App installation token: scoped to the repositories you name, holding only
the permissions you name, and dead in an hour whether or not anyone remembers
it.

That last property is why the app won over the alternatives. A deploy key and a
fine-grained token both work, and both stay valid until somebody deletes them.
An unattended system that depends on remembering to revoke a credential will
eventually forget. The app was also the cheaper option in the end: its token is
a single-line string, so the delivery path and the audit that already carry the
subscription token (`worker-vm.md`) carry this one unchanged, where an SSH
deploy key would have needed an `ssh-agent` and a multi-line audit.

The cost is one long-lived secret on the host — the app's private key. That is
the same machine and the same trust boundary that already holds the subscription
token, so it is not a new class of exposure. It is worth saying out loud
regardless.

## What the token cannot do

It cannot refuse a force-push. No credential GitHub issues can.

A credential decides **where** a worker may write. A ruleset on the target
repository decides **how**. Those are separate mechanisms, which is why this
work carries two assumptions rather than one: A8 asks whether the credential
stays off argv and disk and dies with the run, and A9 asks whether the forge
enforces the write constraints. Only the first is about anything on this page.

The consequence is worth stating plainly, because it cuts against how the
containment decision was first written. "Constrain the operation, not the
repository" reads as though the constraint travels with the credential. It does
not. Every repository a worker may push to has to carry its own ruleset.

## Registering the app

One-time, and only you can do it. There is an API of sorts — the app-manifest
flow, `POST /app-manifests/{code}/conversions` — but it still requires a person
to approve the manifest in a browser, so it buys nothing here.

Go to [the new-app page](https://github.com/settings/apps/new) while signed in
as the account that owns the target repositories.

1. **Name** it something identifiable, e.g. `barbarosa-worker`. The name is
   global across GitHub, so it may need a suffix.
2. **Homepage URL** takes any value. `https://github.com/roman` is fine.
3. **Uncheck "Active" under Webhook.** There is nothing to receive, and leaving
   it on forces you to supply a URL.
4. Under **Repository permissions**, grant **Contents: Read and write**. That is
   what a push needs. Grant nothing else — the token can be narrowed further at
   minting time, but never widened past the installation.
5. Under **Where can this GitHub App be installed?**, choose **Only on this
   account**.
6. Create it, then note the **App ID** from the settings page.
7. Scroll to **Private keys** and **Generate a private key**. GitHub downloads a
   `.pem` once and keeps no copy. Put it somewhere the dispatcher can read and
   nothing else can.
8. **Install** the app — the sidebar has *Install App* — and select **Only
   select repositories**, naming the ones a worker may push to.

Step 8 is the blast radius. An app installed on every repository hands every
minted token the reach of every repository, and the `--repo` scoping below
becomes the only thing standing between a bug and the lot.

## The two halves, and which one is the secret

The app id and the private key are separate things and both are needed. The id
is a small integer naming which app is asking, and it goes in the JWT's `iss`
claim. The key signs that JWT. GitHub looks the app up by the id and then checks
the signature against the public half it holds, so neither proves anything on
its own — and a wrong id and a wrong key both come back as a 401, which is why
they are worth telling apart before the call rather than after it.

Only the key is a secret. On this machine they live beside each other and their
modes say which is which:

```
~/.config/barbarosa/app.id    4542395, from the app's General page
~/.config/barbarosa/app.pem   mode 600, downloaded once and never again
```

The installation is `152546523`, on `roman/barbarosa-spike-target` alone.

## Minting a token

```
nix run .#spike-push-token -- \
  --app-id "$(cat ~/.config/barbarosa/app.id)" \
  --private-key ~/.config/barbarosa/app.pem \
  --repo roman/barbarosa-spike-target
```

The token goes to stdout and nothing else does, so it pipes straight into a
worker the way the subscription token already does. Progress goes to stderr.

`--repo` does two jobs: it finds the installation, and it scopes the token to
that one repository. A token minted for one repository cannot push to another
the app happens to be installed on. `--permissions` narrows further and defaults
to `{"contents":"write"}`.

`--jwt-only` stops after signing the app JWT and prints that instead. It reaches
no API. What it proves is narrow: that the PEM signs. It does not check the app
id — any numeric value signs happily — and it compares no clock to GitHub's. Its
other job is being the seam the test suite works against.

Treat its output more carefully than a token, not less. The app JWT mints tokens
for every installation the app has, so it is the wider of the two credentials.
It is the one thing on this page that argues against the page's own thesis, and
it exists because a test suite that cannot reach GitHub still has to prove the
signing is right.

## Two details that would quietly break A8

**The JWT never reaches argv.** `curl` takes its `Authorization` header from a
config file on stdin, which is a pipe. Passing `-H "Authorization: Bearer …"`
would put a live credential where `ps` can read it. `gh` is not used for the
same reason and a simpler one: it sends the operator's own authorization header,
and the operator's identity is what this whole exercise keeps out of the loop.

**Pushing must not write the token to disk.** Putting it in a remote URL lands
it in `.git/config`; passing it as `git -c http.extraHeader=…` lands it in
argv. Both break A8 by the back door. The route that holds is a credential
helper that reads the token from the environment.

That last choice deserves naming rather than sliding past. `/proc/PID/environ`
is neither argv nor disk, so it satisfies A8 as worded, and it is still readable
by anything running as the same user on that worker. This is not a loophole
found here: it is the same accepted exposure A6 already recorded for the
subscription token, which is why `spike-audit.sh` reports `environ_hits` as
expected-nonzero rather than as a failure. The environment is a deliberately
trusted channel on a worker whose whole job is to run one session. If that ever
stops being true, both credentials are wrong together, not this one alone.

## How a token reaches a worker

`sandbox-lib.sh` pipes it in on the launch's stdin, one line, read into a shell
variable, exactly as the subscription token travels. The helper described above
is configured in the guest clone at seeding time and holds the variable's name
rather than its value.

`dispatch-lib.sh` sends it one machine earlier. An orchestrator droplet takes
three secrets on stdin — the subscription token, the DigitalOcean token, then
this one — and hands this one on to the worker it creates. Nothing about the
credential changes across that extra hop; it is still one line, still off argv,
still off disk.

The hour matters more there than it does on a laptop. A token minted at dispatch
is spent by a run that starts a minute or two later, which fits. A design that
made a job wait — a queue, a pool with nothing free — would hand a run a
credential that had already expired, and that is one of the reasons the queue
was cut from release one.

## What is tested, and what is not

`scripts/spike-push-token.test.sh` covers everything before the first API call,
including verifying the signature against a throwaway keypair rather than
trusting that a well-formed JWT is a correctly signed one. A wrongly signed JWT
fails at GitHub as a 401, which reads exactly like a wrong app id.

What the suite cannot reach is GitHub, and SPK6 is where that was answered
instead. A8 and A9 both hold: evidence in
[../spikes/spk6-push-credential.md](../spikes/spk6-push-credential.md).

The app is registered and installed on `roman/barbarosa-spike-target` alone.
A9's answer came with a condition the assumption's wording had hidden: a ruleset
is configuration on a target repository, so the constraint does not travel with
the credential. Every repository a worker can reach needs its own, which is
`bar-yhcu` and is not done.
