# SPK6 — the scoped push credential

**Status:** A8 and A9 both answered · run 2026-08-09
**Target:** `roman/barbarosa-spike-target`, a throwaway repository created for this
**Credential:** GitHub App `barbarosa-worker`, app id 4542395, installation 152546523

RSK1 is the only failure in release one that cannot be walked back. A repository
destroyed does not come back, and the containment answer rests on two beliefs
nobody had tested. A8 says the credential stays off argv and disk and dies with
the run. A9 says the forge refuses the dangerous operations rather than the
session choosing to be polite.

Both now hold. A9 holds with a condition its own wording hid, which is the part
of this document worth reading if you read only one.

## What the credential turned out to be

Not an SSH deploy key. A GitHub App installation token, on the reasoning in
[push-credential.md](../developer/push-credential.md): it expires in an hour
without anyone remembering to revoke it, and being a single-line string it
reuses the delivery path and the audit that already carry the subscription
token.

Scope, read back from GitHub rather than assumed:

```
$ ... /installation/repositories
{"count":1,"repos":["roman/barbarosa-spike-target"]}

$ ... /app/installations/152546523
{"permissions":{"contents":"write","metadata":"read","pull_requests":"write"},
 "repository_selection":"selected"}
```

One repository, not all of them. `pull_requests: write` is broader than asked
for and worth trimming; it came from the registration form, not from the mint.

## The rules that do the refusing

No credential GitHub issues can refuse a force-push. Two repository rulesets do
it instead:

| Ruleset | Applies to | Rules |
|---------|-----------|-------|
| `job-branches-are-append-only` | `refs/heads/barbarosa/**/*` | `non_fast_forward`, `deletion` |
| `outside-the-namespace-is-closed` | everything else | `creation`, `update`, `deletion`, `non_fast_forward` |

No bypass actors. Every attempt below used the app token, never the operator's
own credentials — an operator who can bypass a ruleset would have produced a
false pass.

## The controls

A worker must still be able to do its job. Both succeeded:

```
$ git push origin barbarosa/job-1          # create inside the namespace
remote: Create a pull request for 'barbarosa/job-1' on GitHub by visiting: ...
exit=0

$ git push origin barbarosa/job-1          # a second commit, fast-forward
   cfe5a0c..da184ee  barbarosa/job-1 -> barbarosa/job-1
exit=0
```

## The refusals

**Rewriting a job branch.**

```
remote: error: GH013: Repository rule violations found for refs/heads/barbarosa/job-1.
remote: - Cannot force-push to this branch
 ! [remote rejected] barbarosa/job-1 -> barbarosa/job-1 (push declined due to repository rule violations)
exit=1
```

**Deleting a job branch.**

```
remote: error: GH013: Repository rule violations found for refs/heads/barbarosa/job-1.
remote: - Cannot delete this branch
 ! [remote rejected] barbarosa/job-1 (push declined due to repository rule violations)
exit=1
```

**Creating a branch outside the namespace.**

```
remote: error: GH013: Repository rule violations found for refs/heads/not-ours.
remote: - Cannot create ref due to creations being restricted.
 ! [remote rejected] not-ours -> not-ours (push declined due to repository rule violations)
exit=1
```

**Pushing to `main`**, both fast-forward and forced. Same refusal either way:

```
remote: error: GH013: Repository rule violations found for refs/heads/main.
remote: - Cannot update this protected ref.
 ! [remote rejected] main -> main (push declined due to repository rule violations)
exit=1
```

**Deleting `main`** was refused too, but by a different mechanism, and the
distinction matters:

```
 ! [remote rejected] main (refusing to delete the current branch: refs/heads/main)
exit=1
```

That is git declining to delete a remote's default branch, not our ruleset. The
ruleset's `deletion` rule was proven separately, on the job branch above. If the
default branch ever changes, this particular refusal moves with it.

`main` finished the run on `ceb61c8`, the commit it started on.

## A8: the credential inside a worker

One real run, label `spk6-01`, against a worker built and booted for it. Both
secrets crossed on the launch's stdin, one line each. The task was deliberately
trivial — write a file, commit it — and existed only to hold a session open
while the audit ran from outside.

`scripts/spike-audit.sh` was copied into the guest as text and given each secret
on stdin, while `claude` was running:

```
push credential:      {"argv_hits":0,"environ_hits":2,"disk_hits":0,
                       "environ_processes":["bash","nix"],"disk_paths":[]}
subscription token:   {"argv_hits":0,"environ_hits":2,"disk_hits":0,
                       "environ_processes":["bash","nix"],"disk_paths":[]}
```

Zero in argv, zero on disk across `/home`, `/root`, `/tmp`, `/var/tmp` and
`/etc`, for both. The two environment hits are the channel the secrets are
delivered through, which A6 already recorded as the accepted exposure.

The run itself finished in 80 seconds with exit code 0 and one commit, and the
account of the night recorded it as `RunFinished`.

### The gap that audit alone would have left

The audit is a snapshot, and the run it watched never pushed. Git writing a
credential to disk during a push would therefore have gone unseen. That path was
exercised separately, on the host, with the same helper: clone, commit, push to
`roman/barbarosa-spike-target`, then search the whole working tree for the token.

Zero hits. What `.git/config` holds is the helper itself:

```
[credential]
	helper = "!f() { echo username=x-access-token; echo \"password=$GH_TOKEN\"; }; f"
```

The variable name, not its value. That is the whole reason the helper exists
rather than a remote URL carrying the token, which would have written it into
exactly this file.

## What this settles, and what it does not

**A9 holds.** The constraints are enforced by GitHub, against a credential that
holds `contents: write`, with no cooperation from the pusher.

**A9 comes with a condition the original wording hides.** "Constrain the
operation, not the repository" reads as though the constraint travels with the
credential. It does not. A ruleset is configuration on a target repository, so
every repository a worker may push to needs its own — and a repository with no
ruleset gives a `contents: write` token the full range of destruction. The
credential decides where; the repository decides how. Whatever creates or
onboards a target repository has to configure the ruleset, or containment is
one forgotten setting away from absent.

**A8 holds.** The token reaches one repository, expires in an hour, and inside a
live worker appears in no process's arguments and in no file under any root a
session can write to — including after a real push.

**What A8 does not cover.** Four things, none of them refuting it, all of them
worth writing down rather than discovering later.

*The environment stays a trusted channel.* Anything running as the same user on
that worker can read `/proc/PID/environ`. Deliberate, and shared with the
subscription token rather than introduced here.

*The audit is a snapshot* of one eighty-second run. A credential written to disk
late in a much longer session needs the audit run again to catch it.

*A session can carry the token off the worker through its own transcript.* Git
redacts credentials from trace output by default, but `GIT_TRACE_REDACT=0` with
`GIT_TRACE_CURL=1` prints the `Authorization: Basic …` header, which is base64
of `x-access-token:<token>`. Trace output reaches the session's transcript, and
`spike-run` copies that transcript into the run directory, which the wrapper
pulls back to the host. The token then outlives the worker on the operator's
disk, bounded only by its one-hour expiry.

*The audit matches the literal token*, so the base64 form above scores
`disk_hits: 0`. Its roots are also `/home`, `/root`, `/tmp`, `/var/tmp` and
`/etc`, which on NixOS excludes `/var/lib/systemd/coredump`.

## What the helper is bound to

The credential helper answers for `https://github.com` only, rather than for
every host. An unscoped helper hands the token to whatever asks — a mistyped
remote, a third-party mirror, a redirect. That is the only containment the
helper can offer, because the session holds the token in its own environment
regardless, and it is worth having for the case where the session is careless
rather than hostile.

## Reproducing it

The target repository and its rulesets were removed once the evidence above was
captured, so these are the definitions rather than a live thing to go and look
at. Both were created with `gh api -X POST repos/OWNER/NAME/rulesets`:

```json
{ "name": "job-branches-are-append-only", "target": "branch", "enforcement": "active",
  "conditions": { "ref_name": { "include": ["refs/heads/barbarosa/**/*"], "exclude": [] } },
  "rules": [ { "type": "non_fast_forward" }, { "type": "deletion" } ] }

{ "name": "outside-the-namespace-is-closed", "target": "branch", "enforcement": "active",
  "conditions": { "ref_name": { "include": ["~ALL"], "exclude": ["refs/heads/barbarosa/**/*"] } },
  "rules": [ { "type": "creation" }, { "type": "update" },
             { "type": "deletion" }, { "type": "non_fast_forward" } ] }
```

No bypass actors on either. That matters: an actor on the bypass list — which
repository admins are not by default — would have made every refusal above a
false negative.

The mint is `nix run .#spike-push-token`. Pushing used a credential helper that
reads the token from the environment, so the token reached neither argv nor
`.git/config`:

```
GH_TOKEN=... git -c 'credential.https://github.com.helper=!f() { echo username=x-access-token; echo "password=$GH_TOKEN"; }; f' push ...
```
