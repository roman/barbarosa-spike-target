# Product owner

The documents in this directory answer *what to build and why*. The
architecture documents one level up — `worker-vm.md`, `usage-oracle.md`,
`job-model-decisions.md` — answer *how*, and they change for different
reasons.

The split is worth keeping. A decision about which users to serve first
survives a rewrite of the provisioning code. A decision about how to inject a
credential does not survive a change of cloud provider. Mixing them means
every architectural change looks like it might be a product change.

| Document | What it holds |
|----------|---------------|
| [risks-and-spikes.md](risks-and-spikes.md) | The live register: what is still unknown, ranked worst-first, and the spikes that would settle it. |
| [discovery-notes.md](discovery-notes.md) | What the spec carries, why the morning presentation is load-bearing, and one recorded no-go. |
| [release-1.md](release-1.md) | What the first release is for, what counts as failure, and what was deliberately left out. |
| [archive/](archive/) | Registers whose spikes have reported back. Kept for the record of what was measured and why. |

## How the register moves

`risks-and-spikes.md` holds only open questions. When a spike reports back
and its assumptions are settled, the register it belonged to moves into
`archive/` under the date its phase closed, and a fresh register opens with
whatever is still unknown.

Assumption IDs continue across registers rather than restarting, so a
reference to A6 in a handoff or a spike file keeps pointing at one
assumption for the life of the project. The same goes for spike IDs.

## Why "product owner"

The name comes from Jeff Patton's *User Story Mapping*. It is the role that
owns target outcomes, release slicing, and the decision to pursue an idea or
trash it. barbarosa has one person wearing every hat, so the directory names
the hat rather than the person — which is the point. Deciding what the first
release is for is a different job from deciding how the worker VM gets its
token, and the documents that record those decisions should not sit in the
same pile.
