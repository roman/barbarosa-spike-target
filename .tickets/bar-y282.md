---
id: bar-y282
status: closed
deps: [bar-bwby]
links: []
created: 2026-08-09T07:45:06Z
type: task
priority: 0
assignee: Roman Gonzalez
parent: bar-m36e
tags: [spike, release-1, rsk4]
---
# SPK13: Run a job on machines that are not the laptop

## Context

Something has to hand a job to a worker and stay alive until that job is
done. The documents call it the control plane, or the dispatcher.

No document said what machine it runs on. The ticket was opened to pick one,
and it asked only about the dispatcher.

That was too narrow. A worker is a Lima VM on the laptop, so it sleeps when the
lid does. Moving the dispatcher alone would have left the run dying exactly
as before, for a different reason.

## Problem

If the dispatcher runs on the laptop, it dies when the lid closes and no job
runs. Afterwards there is no damage, no bill, and no work.

That is the same result a good run produces — one where the job ran and a
safety limit stopped it before it did anything expensive. A broken setup and a
working one leave the same evidence, so the broken one reads as a pass. A guard
that was never tested did not hold; it was never asked.

Every other spike sits on top of this one, because each is measuring a run
that may never have happened.

## Decided

Both the dispatcher and the worker move to DigitalOcean, on 2026-08-09. A local
VM has been tested as far as it can be, and provisioning the machine is part of
the workflow under test rather than setup that precedes it.

The image format is settled and proven rather than assumed.
`nix/packages/worker-do-image.nix` builds a 661 MB gzipped qcow2 with
`claude-code` in its closure, using `nixos-generators`' `do` format. It is
marked provisional because it duplicates the package list from
`nix/modules/nixos/worker.nix`, which cannot be imported as it stands: that
module pulls in `${inputs.nixos-lima}/lima.nix`. Both images should end up
sharing one module and differing only in `format`, and that refactor belongs to
whoever starts this.

## What is not yet decided

Whether the dispatcher and the worker share a droplet or take one each. Sharing
is cheaper and couples the thing that must survive to the thing being contained.

How a droplet is created and destroyed, and by what. A droplet billed hourly and
forgotten is the failure SPK11 exists to catch, and `s-1vcpu-2gb` is $0.0179 an
hour.

What replaces the containment `lima.yaml` provided. Nothing is mounted, no ports
are forwarded and no host resolver is shared, all of which existed to protect
the laptop from the guest. A droplet has no laptop to protect. It has a public
address, an SSH surface, and a bill — a different threat model, not a smaller
one.

Whether the existing `nixos-2505` custom image is used as a base. It is NixOS
25.05 from October and this repo pins 25.11, so building fresh is closer to what
the decision asked for.

## Definition of done

- A job is dispatched, and its start time falls **after** the laptop lid closed.
  A job started before the lid does not count: a worker already survives a
  closed connection on its own, under `setsid`
  (`docs/developer/worker-vm.md`), so an early start proves nothing.
- No part of the run depends on the laptop being awake. That is the widened
  claim, and it is what the original ticket would have missed.
- The account carries that job, with its start time. The account is the
  evidence, and the harness writes it — not the session.
- A17 gets its answer written into
  `docs/product-manager/risks-and-spikes.md`, and leaves the live register.

## Where this comes from

- `docs/product-manager/risks-and-spikes.md` — A17 is the belief under test,
  RSK4 is what goes wrong, SPK13 is this work.
- `docs/product-manager/release-1.md` — build order, step 3.

## Notes

**2026-08-10T04:43:38Z**

Decided 2026-08-09: both the dispatcher and the worker move to a DigitalOcean VM. The reasoning is that a local VM has now been tested as far as it can be, and provisioning the machine is itself part of the workflow under test. This widens the ticket: it is no longer only 'where does the dispatcher live' but 'what has to stay awake for a run to happen', and the answer is that nothing on the laptop does. Consequence for the guest image: nix/modules/nixos/worker.nix imports ${inputs.nixos-lima}/lima.nix, which is Lima-specific and cannot travel. What does travel is the rest of that module, which is the package list and the nix settings. nixos-generators has a DigitalOcean format, so the change is likely a format swap plus dropping the lima import rather than a rewrite. Also changes the threat model rather than keeping it: lima.yaml's containment (nothing mounted, no port forwarding, no host DNS) existed to protect the laptop from the guest. A droplet has no laptop to protect, and gains a public address, an SSH surface and a bill.

**2026-08-12T06:56:17Z**

Worker half of the boot proof is done; evidence in docs/spikes/spk13-do-worker-boot-proof.md. The image boots on DigitalOcean: NixOS 25.11, claude-code 2.1.140, disk auto-resized from 7GB to 50GB, SSH key arrives from DO metadata. A headless claude -p returned on the first attempt, and a setsid-detached session finished on its own. spike-audit.sh run inside the guest while three claude processes held the token returned argv_hits 0 and disk_hits 0, matching the Lima result, so A8 survives the platform change for the subscription token. Timings: import 252s, droplet active after 30s, SSH reachable 44s after that, so 74s cold from nothing. Image is nixos-worker-25.11.20260706.cd648d6, DO id 240833320, sfo3. This answers one of the open questions above: the existing nixos-2505 custom image is not used as a base, a fresh 25.11 image is. Untouched by this run: the dispatcher, the closed lid, the account row, getting a branch back, the push credential (only the subscription token was audited, so half of A8 is still Lima-only), and a session running with write permissions rather than --permission-mode plan.

**2026-08-15T06:26:32Z**

The two worker images now share one module, which the Decided section
above asked for and marked worker-do-image.nix provisional until. The
Lima-specific import moved to nix/modules/nixos/worker-lima.nix, leaving
nix/modules/nixos/worker.nix platform-neutral and imported by both images,
which differ only in format. Verified stronger than a build: both images
evaluate to the same store paths as before the change, so the DigitalOcean
one is still the exact image proven to boot on 2026-08-12
(apb3kwwdpgpi9fm5j74r6vs6bzdbqpg3-digital-ocean-image).

The refactor also closed a latent bug the duplication had hidden. The
DigitalOcean image never set system.stateVersion and was silently taking
whichever release nixpkgs was current, matching the Lima worker's 25.11 only
by coincidence; the next nixpkgs bump would have split them with no warning.
It is now set in the shared module. The unfree predicate for claude-code
moved there too, so adding an unfree package touches one file rather than
three.

Still open on this ticket, unchanged: the transport seam in sandbox-lib.sh
is entirely Lima-shaped, droplet create and destroy is still done by hand,
the dispatcher is untouched, and no run has happened with the lid closed.
Also noted while working: nixos-generators warns on every eval that it is
deprecated, having been upstreamed into nixpkgs as of 25.05. Switching would
change the image store path and so cost a repeat of the boot proof, which is
why it was left alone.

**2026-08-15T07:09:13Z**

The transport seam is done. sandbox-lib.sh now asks a worker for a shell, a
git transport, a URL for a path on it, an identity for the account, a recovery
hint, and a lifecycle, and dispatches each to either lima or digitalocean via
SANDBOX_PROVIDER. The droplet provider drives one that already exists, named by
SANDBOX_DROPLET_IP. The suite went from 50 to 81 assertions.

Widening from one worker per label to a shared droplet exposed state that had
only ever been isolated by Lima giving each label its own VM. The output
directory, the runner script, the guest working tree and the Claude config were
fixed names; spike-batch launches labels concurrently, so on one droplet a
second run would have cleared the first's output, overwritten the runner script
its detached job was still reading, and checked out its own branch in the tree
the first was editing -- with both wrappers then recording a success from
whichever result arrived last. All four now carry the label. A second defect
was already live under Lima: the launch pipeline runs under pipefail, so a
printf that took SIGPIPE marked a launch as failed while the job ran on, which
records RunNeverStarted over a live run. It now reads ssh's status through
PIPESTATUS. The same SIGPIPE race made the test suite fail about one run in
eight; it is 0 of 40 now.

Not done, and known: the droplet connection is not host-key authenticated even
though it carries both secrets, which wants a keypair injected through
cloud-init user-data and pinned per run -- work for whoever automates droplet
creation. Nothing removes per-label state from a droplet that outlives a run, so
runs accumulate clones and out-dirs until one hits ENOSPC and is recorded as
RunCrashed with a real exit code. digitalocean_worker_id records the address,
which DigitalOcean recycles, so the droplet id would be a truer identity once
creation is scripted. spike-batch still reasons about Lima only: its --count
ceiling is justified by host memory and its interrupt message says limactl. And
none of the digitalocean half has run against a real droplet -- it has two
implementations behind the seam, but only the lima one has ever executed.

**2026-08-15T22:10:37Z**

The wrapper now dispatches to a droplet end to end, proved on 2026-08-15 with
two runs against real machines; evidence in
docs/spikes/spk13-do-worker-boot-proof.md. The transport run drove the
provider's own functions: the reachability probe, the seeding push over SSH,
the guest clone and branch, the capture tarred back, and a commit made on the
worker returning on its branch. The dispatch run then exercised the wrapper's
orchestration, which had never run outside Lima: the runner written to the
guest, both secrets over stdin, the setsid detach, the marker polled for, and
an account row carrying the worker, the branch, the start and the ending.

It also closed two gaps the boot proof left open. The push credential reaches
the guest as a name the helper expands rather than a value in .git/config,
which was the half of A8 that had only held under Lima. And per-label guest
paths were confirmed on the machine rather than inferred.

The blocker this found is the next piece of work. Claude Code refuses
bypassPermissions when the user is root, and root is who DigitalOcean's
metadata service installs the SSH key for, so no droplet session can act on the
repository yet. A user created by hand on the same droplet ran the same session
under bypassPermissions and answered normally, so the fix is settled in shape:
the worker module gains an account for sessions, DigitalOcean's key has to
reach it rather than root alone, and digitalocean_ssh and digitalocean_guest_url
stop naming root. That is a new image, so a build, an R2 upload and an import
of roughly ten minutes. Note for whoever does it: useradd warned /bin/bash is
missing, since NixOS keeps bash in the store, so the user's shell needs naming
in the module.

Untouched still: the dispatcher, and the lid. Every command in all three runs
came from an awake laptop.

**2026-08-15T23:21:17Z**

The non-root blocker is fixed and proved on 2026-08-15. The image carries an
unprivileged worker account in wheel, with passwordless sudo and trusted-user
rights from the Nix daemon, which is what nixos-lima gives its guest; the
wrapper connects as that account and checks the uid in the same probe that asks
whether the guest is a worker at all. Evidence in
docs/spikes/spk13-do-worker-boot-proof.md.

Run spk13-02 on droplet 592703149 finished with exit code 0 after 74 seconds
and the account recorded RunFinished with one commit. The branch came back
carrying spk13-evidence.txt. That is a session dispatched to a machine that is
not the laptop, doing what it was asked, with its work arriving here.

Image 241283645 (nixos-worker-wheel-25.11.20260706.cd648d6) replaces 240833320,
which was deleted: the old image could not run a session at all, so keeping it
was paying to store a machine that cannot work.

What is left on this ticket is no longer about the worker. The dispatcher still
runs nowhere but this laptop, and every run so far was started by hand and
watched by an awake machine, so the start time in every account row is this
laptop's. A17 and RSK4 are where they were.

**2026-08-16T00:41:06Z**

The wrapper now creates its own droplet and destroys it when the run ends, proved
on 2026-08-15 with four droplets; evidence in
docs/spikes/spk13-do-worker-boot-proof.md. It destroys only what it created:
SANDBOX_DROPLET_IP still points it at a droplet the operator made, and that one it
leaves alone. Creating takes SANDBOX_DROPLET_IMAGE and SANDBOX_DROPLET_SSH_KEYS,
neither defaulted, because the wrong image runs a session on a machine that is not
a worker and a droplet without a key can only be destroyed. Every droplet it
creates carries the tag barbarosa-worker, so the ones a killed wrapper leaves
behind can be found without knowing their names.

This closes three of the gaps the transport work left open. The account records
the droplet id rather than the address, which DigitalOcean recycles, so two
machines weeks apart no longer read as one worker. A droplet no longer outlives
its run, so per-label clones cannot accumulate to ENOSPC. And --reset is honoured
rather than refused: the one thing that can break its promise on a created droplet
is a machine an earlier run left running, and removing that is what the flag now
does.

Two decisions came out of the runs rather than the design. DigitalOcean allows
duplicate droplet names, so a leftover under this label cannot be told from the
one about to be created; adopting the older one would drive and then destroy the
wrong machine and leave the new one billing, so a leftover stops the run instead.
And --warm and --attach are refused for a droplet the wrapper would create,
because both need a worker that outlives one run. spike-batch warms every label
before running any of them, so without that refusal a batch under this provider
would have created N droplets, handed them all over, and failed every run.

Untouched still: the dispatcher, and the lid. Every one of these runs was started
by hand from this laptop. Also worth knowing: doctl is deliberately absent from
the package's runtimeInputs, because it carries the DigitalOcean token and the one
on the operator's PATH is a wrapper that supplies it -- bundling a bare doctl
shadows that wrapper and authenticates as nobody.

**2026-08-16T04:10:36Z**

The droplet's ssh host key is now pinned, proved on 2026-08-15 with run spk13-05;
evidence in docs/spikes/spk13-do-worker-boot-proof.md. Every connection of a run
carries the subscription token and the push credential, and until now none of them
verified that the machine answering was the one that had been created --
StrictHostKeyChecking=no, UserKnownHostsFile=/dev/null.

Discovery was never available: a droplet generates its host key on first boot and
DigitalOcean publishes no console output to read a fingerprint from, so the only
channel to the machine was the connection the key would be verifying. Creating the
droplet from a script is what changes that, because the creator can choose the key
instead of discovering it. The wrapper generates an ed25519 keypair per run, passes
the private half in user-data, pins the public half in a known_hosts for that run
alone, and connects with StrictHostKeyChecking=yes and
HostKeyAlgorithms=ssh-ed25519. git gets the same options: the seeding push and the
branch fetch are the two largest transfers of a run. The image carries one host key
of one type so sshd has no second key to offer, and nixpkgs' digitalocean-init is
turned off because it reads the same user-data field expecting a Nix expression.

The first image failed every connection, and the shape of that failure is the part
worth keeping. The unit was ordered Before=sshd.service; so is sshd-keygen.service,
and nothing ordered the two against each other. sshd-keygen runs a local ssh-keygen
with no dependencies while this unit waits on the metadata service to fetch over
the network, so it lost by seven seconds. The ConditionPathExists guard that stops
a reboot overwriting the key then turned the lost race into a skip: systemd
recorded the unit as satisfied, sshd came up serving a key nobody chose, and
nothing in the journal said a key had been rejected. Adding sshd-keygen.service to
the Before list is the fix, and ordering is enough because sshd-keygen re-checks
the file in its own script.

New image is 241333869 (nixos-worker-hostkey2-25.11.20260706.cd648d6); 241333307
was deleted, having never worked, and 241283645 is kept as the last image without
pinning. A droplet named by SANDBOX_DROPLET_IP keeps the old behaviour and says so
on stdout, because its key is one this wrapper never chose.

Worth knowing for whoever works on the image next: the test suite was green at 125
assertions while the image could not boot into a usable state. It stubs ssh and
doctl and never builds a machine, so the module half of any change like this has no
coverage. A nixosTest would close that; nothing in this repository builds one yet.

**2026-08-16T19:34:42Z**

The dispatcher runs on a droplet, proved on 2026-08-16 with five dispatches and
seven droplets, all destroyed; evidence in
docs/spikes/spk13-do-worker-boot-proof.md.

spike-dispatch creates an orchestrator droplet, pushes the repository to it,
builds spike-orchestrate there, starts it detached and waits until it says it
has begun. Then it returns. That droplet creates the worker, runs the job,
fetches the branch, pushes the branch and the account row to the target
repository, deletes its worker key from the DigitalOcean account and deletes
itself. Run spk13-09: the dispatch returned at 19:30:31Z and the account's
started_at is 19:31:22Z, stamped by the orchestrator, on a worker this laptop
never touched. RunFinished, exit 0, one commit, and the commit is on GitHub at
barbarosa/work/spk13-09.

Reuse between jobs was built first and cut. It needs a queue, and
docs/developer/job-model-decisions.md rejects queueing in favour of admission
control over a pool of workers -- where the machine worth keeping warm is the
worker with its object store, not the thing in front of it. Six of the eight
criticals code-critic found were consequences of the reuse alone. bar-j6uh
records what that attempt found so the backlog work starts from it.

Four defects that the suites could not see, because they stub ssh and doctl and
never build a machine:

- spike-orchestrate inherited lima and qemu from spike-sandbox. nix/lib/lima.nix
  overrides the package, so it is not in the binary cache and a droplet built
  both from source before it could start. The provider is now a build-time
  choice; the closure went from 2.3 GiB to 426 MiB.
- The detached orchestrator read its secrets from stdin and got EOF. A
  background job in a non-interactive shell has its stdin redirected from
  /dev/null before any explicit redirection. The read failed, errexit ended the
  script silently, and the droplet died with an empty log. The far-side shell
  now reads the three lines and exports them, which is what sandbox_launch_spike
  has always done.
- spike-sandbox takes the project from `git rev-parse --show-toplevel`, and the
  orchestrator's runner starts in the account's home. The job died before it
  reached a worker.
- The branch fetch locks on a file under the state directory, and only the Lima
  path ever created that directory. Run spk13-08 recorded RunFinished with exit
  code 0 and commits: null -- the row's way of saying the branch never came
  back -- while the work sat on a worker about to be destroyed.

Also settled: a droplet can delete itself. It reads its own id from
http://169.254.169.254/metadata/v1/id, DELETE /v2/droplets/<id> answers 204 with
the connection alive long enough to print it, and the droplet stops being listed
four seconds later. /run/do-metadata/v1.json holds the same id and is root-only,
correctly, since it also carries the machine's ssh host key. And the push
credential works against GitHub from a droplet, into a namespace the two SPK6
rulesets cover; those were recreated on roman/barbarosa-spike-target.

What is left on this ticket is the lid, and only that. A17's wording is about
the dispatcher and the dispatcher has moved. RSK4 wants one run whose started_at
falls after the laptop physically closed, and nothing but an operator closing a
laptop can produce it.

**2026-08-18T13:44:42Z**

The lid closed, and the run happened without it. Run spk13-10 on 2026-08-18,
orchestrator droplet 593173806 and worker 593174142, dispatched from this laptop
at 04:03 UTC. The lid closed at 04:06:11 and the machine began suspending two
seconds later; the account's started_at is 04:06:35, so the job began 22 seconds
into the suspend. It finished at 04:08:07 with exit code 0 and one commit, pushed
its branch and its account row to GitHub, and both droplets deleted themselves by
04:08:26. The lid did not open again until 13:27:46, and the result was waiting in
the target repository rather than on either machine.

Four independent clocks carry that timeline and only one of them is this laptop's:
systemd-logind for the lid and the suspend, DigitalOcean's action log for both
droplet lifetimes, the orchestrator's clock for the account row, and the worker's
own clock in the file the session committed. Cost was about a fifth of a cent for
under five minutes of two s-1vcpu-2gb droplets.

One detail recorded rather than smoothed over: the worker droplet was created two
seconds before the lid closed. The definition of done asks for the job's start
time to fall after the lid, which it does by 24 seconds, and it asks that
deliberately because a worker already survives a closed connection under setsid.
A machine existing early proves nothing either way. What the margin does show is
that the operator had about 50 seconds between the dispatch returning and the run
starting, and used 26 of them. Anything that shortens that gap makes this test
harder to perform by hand.

That was the last open item. A17 has left the live register and RSK4 is marked
settled in docs/product-manager/risks-and-spikes.md; the evidence section is in
docs/spikes/spk13-do-worker-boot-proof.md under "The lid, on 2026-08-18"; the
release plan carries a pointer to it. Closing.
