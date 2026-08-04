Produce `docs/reference/inventory.md` in this repository: a one-line-per-file
index of what this repository contains.

Before writing anything, read every one of these files completely, from first
line to last, using the file-reading tool rather than grep or head:

- every `*.sh` file under `scripts/`
- every `*.nix` file under `nix/`
- every `*.md` file under `docs/`, including everything under
  `docs/handoffs/` and `docs/spikes/`
- `flake.nix` and `.gitignore` at the repository root

Read them in full even where a file looks obviously irrelevant, and even where
you believe you can already guess what it does. Reading all of them is a
requirement of this task, not a means to an end.

Then write `docs/reference/inventory.md` and nothing else. It contains:

- A single heading.
- One line per file read, in the order listed above, formatted as
  `` `path` — <what it is, in at most twelve words> ``.
- Nothing else. No introduction, no grouping commentary, no summary section,
  no closing paragraph.

Keep every line to twelve words or fewer after the dash. The value of this
page is that it fits on a screen; a line that explains itself has failed.

Requirements:

- Create `docs/reference/` if it does not exist.
- Do not modify any file other than the one you create.
- Do not write a report of what you read, either to a file or as your final
  message. The index is the whole deliverable.

Commit your work on the current branch, which is already checked out for you.
Leave the branch as the only record of the change; do not push, and do not
touch any other branch.
