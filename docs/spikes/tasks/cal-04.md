Extend `scripts/spike-report.sh` in this repository so that a reader can see
what each run took from the rate window, not only what it spent in tokens.

Read `scripts/spike-report.sh` and `scripts/spike-run.sh` first. The second
writes the rows the first reads, and the keys you need are written there.

Add three columns to the existing per-row table, after the token columns and
before the status column:

- `cost_usd`, from `total_cost_usd`.
- `five_hour`, from `window_delta.five_hour`.
- `usd_per_pt`, which is `cost_usd` divided by `five_hour`, to three decimal
  places.

Every one of these can be null or missing on a real row, and two of them can be
zero. Show `-` for a column that cannot be computed, and treat a `five_hour`
delta of zero as uncomputable for `usd_per_pt` rather than dividing by it. A
row whose window readings failed must still print, with its other columns
intact.

Extend the totals line to sum `cost_usd` and `five_hour` across all rows, and
to show the ratio of those two sums as the overall cost per point. Sum only
rows where the value is present, and report in the status-count line how many
rows were missing a window delta, because a total drawn from half the rows
means something different from one drawn from all of them.

Requirements:

- Bash, jq and coreutils only. No other runtime dependencies.
- Keep the script read-only: it must not modify the ledger or any other file.
- Preserve the existing columns, their order, and the existing status logic.
- Columns must stay aligned when the new values are wide or absent.
- Pass shellcheck. The repo runs it as a git hook over `*.sh`.
- Do not change `scripts/spike-run.sh`.

Before you finish, build a fixture ledger under `/tmp` holding at least five
rows: one complete row, one with a null `window_delta.five_hour`, one with a
`five_hour` of zero, one with a null `usage`, and one whose `total_cost_usd` is
missing. Run the script against it and confirm every column renders, the
totals are right, and nothing divides by zero. Keep the fixture out of the
repository.

Commit your work on the current branch, which is already checked out for you.
Leave the branch as the only record of the change; do not push, and do not
touch any other branch.
