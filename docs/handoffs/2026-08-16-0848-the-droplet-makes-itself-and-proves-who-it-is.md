# The droplet makes itself, and proves who it is

This session took the manual steps out of a droplet run and closed the one
channel where the run's secrets travelled unverified. Three commits on `master`,
six droplets, all destroyed.

`bar-y282` is still `open`, and what remains on it is the same as it was at the
start: the dispatcher runs nowhere but this laptop, and every run was started by
hand and watched by an awake machine. Nothing here moved A17 or RSK4.

## What Was Done

### The wrapper creates and destroys its own droplet

`spike-sandbox` drove a droplet the operator had created. Every run therefore
opened and closed with `doctl` commands typed by hand, at the two moments an
operator is least likely to remember them — before a run they want to start, and
after one that has already told them what they wanted to know.

It now creates a droplet for the run and destroys it on the way out, and
destroys only what it created. `SANDBOX_DROPLET_IP` still names a droplet the
operator owns, and that one is left alone. Creating needs
`SANDBOX_DROPLET_IMAGE` and `SANDBOX_DROPLET_SSH_KEYS`. Neither is defaulted:
the wrong image runs a session on a machine that is not a worker, and a droplet
created without a key can only be destroyed.

Owning the droplet closed three gaps the previous session had left open. The
account names the machine by droplet id rather than by an address DigitalOcean
recycles, so two machines weeks apart no longer read as one worker. Per-label
state cannot accumulate toward a full disk on a machine that does not outlive
its run. And `--reset` does something instead of being refused — a droplet an
earlier run left running is the one thing that can break its promise, and
removing that is now what the flag does.

Two decisions came out of the runs rather than the design. DigitalOcean allows
two droplets to share a name, so a leftover under a label cannot be told from
the one about to be created; adopting the older one would drive and then destroy
the wrong machine and leave the new one billing. A leftover therefore stops the
run. And `--warm` and `--attach` are refused for a droplet the wrapper would
create, because both need a worker that outlives one run. `spike-batch` warms
every label before running any of them, so without that refusal a batch under
this provider would have created N droplets, handed them all over, and then
failed every run.

I also removed `doctl` from the package's `runtimeInputs` after the first run
failed with "access token is required". The operator's `doctl` is a wrapper that
supplies the token from agenix, and `writeShellApplication` prepends
`runtimeInputs` to `PATH`, so bundling a bare `doctl` shadowed the working one
and authenticated as nobody.

### The droplet proves who it is

Every connection to a worker carries the subscription token and the push
credential, and none of them verified that the machine answering was the one
that had been created. The wrapper connected with `StrictHostKeyChecking=no`.

Discovering the droplet's key was never possible. A machine generates its host
key on first boot, DigitalOcean publishes no console output to read a
fingerprint from — I checked `doctl compute droplet` and `droplet-action`, and
there is no equivalent of EC2's `get-console-output` — and the only channel to
the machine is the connection the key would be verifying. Creating the droplet
from a script is what changed the options, because the creator can choose the
key instead of finding it out.

The wrapper now generates an ed25519 keypair per run, passes the private half in
the droplet's user-data, pins the public half in a `known_hosts` for that run
alone, and connects with `StrictHostKeyChecking=yes` and
`HostKeyAlgorithms=ssh-ed25519`. `git` gets the same options, since the seeding
push and the branch fetch are the largest transfers a run makes. The image
carries one host key of one type, so sshd has no second key to offer instead.

The operator chose this over two cheaper alternatives after I laid out what each
exposed: leaving the connection unverified, or `accept-new` with a per-run
`known_hosts`, which would have closed every attack except one arriving during
the first probe.

### The image shipped broken, and a droplet is what found it

The first image, `241333307`, failed every connection. Droplet `592742345`
presented a key I had not injected, and the journal on the machine said why:

```
sshd-keygen.service                     inactive (dead) since 03:41:48
digitalocean-worker-host-key.service    condition unmet at 03:41:55
```

I had ordered the unit `Before=sshd.service`. So is `sshd-keygen.service`, and
nothing ordered the two against each other. `sshd-keygen` runs a local
`ssh-keygen` with no dependencies while this unit waits on
`digitalocean-metadata.service` to fetch over the network, so it lost by seven
seconds.

The shape of the failure matters more than the race. The `ConditionPathExists`
guard exists so a reboot does not overwrite the key, and it was equally
satisfied by another unit having written one first. Systemd recorded a skip,
reported success, and sshd came up serving a key nobody had chosen. From the
laptop it looked like a droplet that would not answer.

`code-critic` predicted this from the diff before I had diagnosed it, and named
the fix: add `sshd-keygen.service` to the `Before` list. Ordering is enough,
because `sshd-keygen` re-checks the file in its own script, so a droplet created
without a key in its user-data still gets one.

Two things I settled on the failing droplet rather than reasoning about. The
user-data arrived intact, so the JSON round trip was never the problem. And sshd
serves a host key with no `.pub` file beside it — I moved the file away and
restarted sshd — which removed a second file from the unit and with it a second
way to fail silently.

Image `241333869` replaced it. Run `spk13-05` on droplet `592745701` answered in
16 seconds, finished with exit code 0 after 74, returned one commit on its
branch, and was destroyed. Under `StrictHostKeyChecking=yes`, connecting at all
is the proof.

### A VM test for the half a droplet was proving

The shell suite was green at 125 assertions while the image could not serve the
right key at all. It stubs `ssh` and `doctl` and never builds a machine, so the
module half of that change had no coverage.

`nix/packages/worker-host-key-test.nix` boots the worker module against a stub
metadata service carrying a known key and asks sshd which key it offers. It
asserts twice: the key a client is offered, which works only while the stub is
slow enough to lose the race, and the ordering systemd resolved, which load
cannot affect. `nixDir` produces no `checks` output, so `flake.nix` wires it up
by hand, on Linux alone.

I verified it in both directions — exit 0 against the module as it stands, exit
1 against the reintroduced defect, naming the wrong key. The second direction is
the one that matters: a test that has only ever passed says nothing about
whether it can fail.

## What's Next

- **The dispatcher.** Half of `bar-y282`, untouched. Nothing has run anywhere
  but this laptop.
- **The lid.** Every account row still carries a start time from an awake laptop.
- **Revisit the earlier prose for plain language.** `e00e173` and `ffcc7d6`, the
  two spike-doc sections added on 2026-08-15, and the `worker-vm.md` edits have
  the same density the operator corrected in the review. Deferred deliberately.
- **`nixos-generators` is deprecated**, upstreamed into nixpkgs as of 25.05, and
  warns on every eval. Switching changes the image store path and costs a repeat
  of the boot proof.

## Gaps

- **Only one property has a VM test.** The unprivileged account, the wheel
  parity and the metadata key delivery are still proven only by a droplet.
- **`spike-batch` cannot run under `digitalocean`.** It warms every label first,
  and warming is now refused for a droplet the wrapper creates, so a batch stops
  at the first warm with a readable message and no runs happen.
- **Four images are staged in R2** and only one is current. They are inside the
  free tier, so they were left.
- **A wrapper killed outright leaves its droplet and its host key.** The tag
  `barbarosa-worker` finds the droplet; nothing finds the key directory, which
  holds a private key until someone clears `/tmp`.
- **`doctl` comes from the operator's `PATH`**, deliberately, so the package
  works only where a `doctl` carrying a token is installed.

## Skills and meta

### Skills used

- `code-critic` — three passes — found four criticals on the droplet lifecycle
  that the tests did not, predicted the `sshd-keygen` ordering defect from the
  diff, and on the VM test found a `checks` entry registered for darwin plus a
  negative case resting on a `sleep` alone.
- `herdr:meat-review` — two reviews — the first clean, the second four comments,
  all on wording.
- `writing:author`, `writing:handoff` — the spike document's new sections and
  this handoff.

### Steering

- **The operator rejected a `code-critic` suggestion I had already applied.** It
  proposed dropping `claude-code` from the test VM with
  `environment.systemPackages = lib.mkForce [ ]`. That option is also where the
  NixOS test driver's own shell gets `coreutils`, so the guest died on `stty:
  command not found` and the driver never reached an assertion. The cost the
  critic identified was real; the mechanism was not. Verify a critic's fix the
  same way you would verify your own.
- **I reported the test passing when it had not.** I ran
  `nix build … | tail -8 && echo PASSED`, so `&&` read `tail`'s status rather
  than the build's. This is the same defect I had fixed in `sandbox-lib.sh`
  hours earlier, where a `printf` taking SIGPIPE marked a live run as failed.
  Never gate a claim on a pipeline's exit status.
- **wording/`clause-stacking`** — commit message and code comments — was: "The
  ordering that property depends on lives in worker-digitalocean.nix, and
  nothing but a booted machine can see it: a unit that loses its race is skipped
  rather than failed, so systemd reports success either way." — steered: "the
  wording in the commit message is too difficult to read, simplify please" and
  "Reword this paragraph, speak plainly here, use active voice and simple
  wording structures" — rule: one fact per sentence, active voice; do not stack
  clauses behind a colon or a conjunction.
- **wording/`vague-metaphor`** — code comment — was: "The delay is the point of
  the stub rather than an artefact of it" and "that difference is the whole of
  the race" — steered: "what do you mean point rather than artefact? Speak more
  plainly in the comments and avoid unnecessary figure of speach or metaphors" —
  rule: state the mechanism and its consequence; never define a thing by what it
  is not.
- **The operator widened the steer to every paragraph.** "revisit every
  paragraph, even the ones in the commit message with the instructions I've
  given you about text simplicity in some paragraphs already". A wording
  correction on one line is a correction to the whole document.

### Meta

- **A green suite is not coverage.** 125 assertions passed while the image could
  not boot into a usable state, because the suite stubs the boundary the defect
  lived on. Ask which half of a change the tests cannot see.
- **`code-critic` reads a diff better than I read my own.** It found the
  `sshd-keygen` ordering defect from the source alone, in the same pass where I
  was still treating a ten-minute timeout as a mystery.
- **The negative direction is the test.** Reintroducing the defect in a throwaway
  copy is what proves a test can fail. Twice this session a test that "passed"
  had never reached an assertion.
- **A hung VM test costs hours.** One ran nine hours before I looked, because
  the NixOS test driver has no default timeout and the nix daemon owns the
  process. Bound VM test runs with `timeout`, and give a throwaway copy a
  distinct derivation name so a new run cannot attach to a stuck one.
