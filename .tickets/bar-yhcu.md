---
id: bar-yhcu
status: open
deps: []
links: []
created: 2026-08-10T04:39:40Z
type: task
priority: 1
assignee: Roman Gonzalez
tags: [rsk1, containment]
---
# Put a ruleset on every repository a worker can reach

## Context

SPK6 settled A9 on 2026-08-09, and not in the shape the assumption was written
in. No credential GitHub issues can refuse a force-push. A ruleset on the target
repository refuses it, and a ruleset is configuration on that repository rather
than anything the credential carries.

So "constrain the operation, not the repository" describes the intent correctly
and the mechanism wrongly. The operation is constrained *by* the repository.

## Problem

A repository with no ruleset gives a `contents: write` token the full range of
destruction. RSK1 is the one failure in this project that cannot be walked back.

Right now no repository has one. The two the spike used were created by hand on
a throwaway target and deleted with it, so any repository barbarosa is pointed
at today is unprotected. Nothing notices that, and nothing would.

## What is not yet decided

Where the configuring happens. An onboarding step run once per repository, a
check at admission time that refuses to dispatch to an unprotected repository,
or both. These are different amounts of work and only one of them fails safe.

Whether `barbarosa/**` is the namespace. It was a placeholder in the spike, and
`spike/<label>` is what the wrapper cuts today.

What to do when a repository already has a ruleset that differs — correct it,
refuse it, or leave it and report.

Whether an organisation-level ruleset covers many repositories at once. Nobody
has checked, and if it does, most of this ticket goes away.

## Definition of done

- Something repeatable configures both rulesets on a named repository. A `gh api`
  call typed by hand is what exists now and is what this replaces.
- The definitions match the ones in `docs/spikes/spk06-push-credential.md`,
  including the absence of bypass actors. An actor on that list turns every
  refusal the spike captured into a false negative.
- A repository without them either cannot be dispatched to, or the gap reaches
  somebody. Which of those is the open question above.

## Where this comes from

- `docs/spikes/spk06-push-credential.md` — the spike that found it, with the
  refusals and the exact ruleset definitions.
- `docs/product-manager/risks-and-spikes.md` — RSK1, and the two standing
  requirements it now carries.
