# Product manager

The documents here answer *what to build and why*. The developer documents
in [../developer/](../developer/) answer *how*, and they change for different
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
