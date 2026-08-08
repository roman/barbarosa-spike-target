# Product owner

The documents in this directory answer *what to build and why*. The
architecture documents one level up — `worker-vm.md`, `usage-oracle.md`,
`job-model-decisions.md` — answer *how*, and they change for different
reasons.

The split is worth keeping. A decision about which users to serve first
survives a rewrite of the provisioning code. A decision about how to inject a
credential does not survive a change of cloud provider. Mixing them means
every architectural change looks like it might be a product change.

| Document | Why you would open it |
|----------|-----------------------|
| [risks-and-spikes.md](risks-and-spikes.md) | To check whether something is proven before building on it. |
| [discovery-notes.md](discovery-notes.md) | To find what an earlier session already settled, before rediscovering it. |
| [release-1.md](release-1.md) | To settle an argument about scope. |
| [archive/](archive/) | To see what a closed question was measured against, rather than reopening it. |

## How the register moves

`risks-and-spikes.md` holds only open questions. When a spike reports back
and its assumptions are settled, the register it belonged to moves into
`archive/` under the date its phase closed, and a fresh register opens with
whatever is still unknown.

Assumption IDs continue across registers rather than restarting, so a
reference to A6 in a handoff or a spike file keeps pointing at one
assumption for the life of the project. The same goes for spike IDs.
