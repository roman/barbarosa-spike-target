# SPK6 — the scoped push credential

**Status:** A9 answered · A8 half answered · run 2026-08-09
**Target:** `roman/barbarosa-spike-target`, a throwaway repository created for this
**Credential:** GitHub App `barbarosa-worker`, app id 4542395, installation 152546523

RSK1 is the only failure in release one that cannot be walked back. A repository
destroyed does not come back, and the containment answer rests on two beliefs
nobody had tested. A8 says the credential stays off argv and disk and dies with
the run. A9 says the forge refuses the dangerous operations rather than the
session choosing to be polite.

A9 is now answered, with the refusals below. A8 is answered on scope and expiry
and unanswered on hygiene, because the thing that delivers a token into a worker
is not built yet.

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

**A8 is half answered.** The token reaches one repository and expires in an
hour, both read back from GitHub rather than assumed. Whether it stays off argv
and off disk *inside a worker* is untested, because nothing yet carries a token
into one. `spike-push-token` mints; the delivery half is unbuilt.

## Reproducing it

The mint is `nix run .#spike-push-token`. Pushing used a credential helper that
reads the token from the environment, so the token reached neither argv nor
`.git/config`:

```
GH_TOKEN=... git -c 'credential.helper=!f() { echo username=x-access-token; echo "password=$GH_TOKEN"; }; f' push ...
```
