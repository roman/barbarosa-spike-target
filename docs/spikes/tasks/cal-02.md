Write `docs/reference/spike-run.md` in this repository: a reference page for
`scripts/spike-run.sh`, aimed at someone who has to read a ledger row and work
out what it means.

Read `scripts/spike-run.sh` once, in full. You may also read
`scripts/spike-window.sh`, because `spike-run` calls it and records its output.
Do not read anything else, do not search the repository, and do not run the
script. This page documents what the source says.

Cover, at length and in prose rather than in bullet fragments:

- Every command-line flag: what it means, why it is required rather than
  defaulted, and what a wrong value does to the row that comes out.
- Every key in a ledger row, in the order the script writes them. For each,
  say where the value comes from, what it means, and what it looks like when
  the thing it describes did not happen. `usage`, `model_usage`, `is_error`,
  `subtype`, `api_error_status`, `window_before`, `window_after` and
  `window_delta` can all be null on a real row, and a reader needs to know
  which absence means what.
- The conditions under which `window_delta` comes back null, and why each of
  them is a deliberate refusal to report a number rather than a failure.
- The environment variables the script records rather than uses, and why a run
  taken with any of them set is not comparable to one taken without.
- The failure modes: what the script does when the task file is missing or
  empty, when the repo directory does not exist, when the window poll fails,
  and when the result JSON is not an object.
- What the run directory holds after a run, and what each file in it is for.

Write it as continuous reference prose with headings. Explain why the script
makes the choices it makes, not merely what each line does — the source already
says what. Where the script carries a comment explaining a decision, absorb the
reasoning into the page rather than quoting it.

Length is not a target, but this page should be thorough enough that someone
can interpret any ledger row without opening the script.

Requirements:

- Create `docs/reference/` if it does not exist.
- Markdown, wrapped at 80 columns, matching the style of `docs/developer/worker-vm.md`.
- Do not modify `scripts/spike-run.sh` or any other file.

Commit your work on the current branch, which is already checked out for you.
Leave the branch as the only record of the change; do not push, and do not
touch any other branch.
