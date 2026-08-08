# barbarosa documentation

Documents are filed by the role that would go looking for them, so that a
perspective on the project can be read end to end without picking it out of a
flat directory.

| Directory | Whose perspective | What it answers |
|-----------|-------------------|-----------------|
| [product-manager/](product-manager/) | Product manager | What to build, why, in what order, and what is still unproven |
| [developer/](developer/) | Developer | How the machinery works and why it was built that way |
| [spikes/](spikes/) | Developer | What each spike ran and what it measured |
| [handoffs/](handoffs/) | Whoever picks the work up next | What happened in a working session, dated |
| [reference/](reference/) | Any | Generated inventories and lookup tables |

`vision.md` and `brief.md` stay at this level deliberately. They describe the
whole project rather than one role's view of it, and they are the two
documents a newcomer should read first — filing them under a role would bury
the front door.

## Filing a new document

Ask which role would go looking for it, not which role wrote it. A note on
credential injection belongs in `developer/` even when a product decision
prompted it, because the developer is who needs it later.

When a document belongs to no role — a whole-project statement, a generated
artifact — it stays at this level or in `reference/`. Resist inventing a role
directory for a single file.
