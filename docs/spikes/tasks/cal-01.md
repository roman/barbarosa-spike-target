Implement `scripts/spike-window-cache.sh` in this repository: a caching front
end for `scripts/spike-window.sh`.

The usage endpoint that `spike-window.sh` reads rate-limits its own reading,
separately from the token window it reports on. Polling it every ten seconds
gets three readings and then HTTP 429 for minutes; polling every thirty seconds
gets about sixteen readings before the same refusal. A governor that polls
before every dispatch has to serve most of those calls from a cache, which is
what this script is for.

Input is a cache file path and a freshness bound, both required:

    spike-window-cache --cache-file F --ttl-seconds N

Output on stdout is a single JSON object: the snapshot `spike-window.sh`
produces, with one added key `cache` holding `{state, age_seconds,
cache_file}`. Do not otherwise reshape the snapshot; a caller reading
`.five_hour.utilization` must find it in the same place either way.

`state` is one of:

- `miss` — no usable cache file existed, so the endpoint was polled.
- `hit` — the cached snapshot was younger than the bound and was served
  without polling.
- `refreshed` — the cached snapshot was older than the bound, and the poll
  that replaced it succeeded.
- `stale` — the cached snapshot was older than the bound, the poll that would
  have replaced it failed, and the cached snapshot was served anyway. The
  poll's own error goes under a `refresh_error` key at the top level.

`age_seconds` is how old the served snapshot was when it was served, and is
`0` on `miss` and `refreshed`.

Locate the poller the way `scripts/spike-run.sh` does, through `SPIKE_WINDOW`
falling back to a path beside this script, because both are installed as
separate store paths rather than as files in one directory.

Requirements:

- Bash, jq, coreutils and util-linux only. No other runtime dependencies.
- Open with `#!/usr/bin/env bash` and `set -euo pipefail`.
- Pass shellcheck. The repo runs it as a git hook over `*.sh`.
- Never write a snapshot whose `error` is non-null into the cache. A cached
  failure is served as a reading for as long as the bound allows, and every
  governor decision taken against it is taken against nothing.
- Hold a lock across the read-poll-write sequence, so that two callers arriving
  together poll once rather than twice, and neither reads a half-written file.
  A run that cannot take the lock waits for it rather than polling anyway.
- Write the cache file atomically, through a temporary file in the same
  directory followed by a rename.
- Exit zero on `hit`, `miss`, `refreshed` and `stale`. Exit non-zero only when
  no snapshot could be served at all — no usable cache and a failed poll — and
  print the failed snapshot on stdout regardless, so the caller keeps the
  diagnosis.
- Reject a `--ttl-seconds` that is not a whole number of seconds, and a
  `--cache-file` whose directory does not exist.
- Never modify any file outside the cache file, its temporary sibling, and the
  ones you create.
- Package it as `nix/packages/spike-window-cache/default.nix`, following
  `nix/packages/spike-settle/default.nix`: a `pkgs.writeShellApplication` that
  reads the script through `builtins.readFile`, names the poller derivation the
  way that file names its own dependency, and lists its runtime inputs.

Before you finish, exercise it against a stub poller you write under `/tmp`
rather than against the live endpoint: one that prints a fixed snapshot, one
that prints a snapshot carrying an `error`, and one that exits without printing
anything. Confirm each of the four states, confirm a failed poll never lands in
the cache, and confirm two callers started at the same moment against a cold
cache poll once between them. Keep the stubs and any fixture out of the
repository.

Commit your work on the current branch, which is already checked out for you.
Leave the branch as the only record of the change; do not push, and do not
touch any other branch.
