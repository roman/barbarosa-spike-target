# barbarosa scaffolded: vision and risk/spike docs written, S1 unblocked

This session created the barbarosa project (`~/Projects/self/barbarosa`) and
its first two pre-code artifacts under `docs/`: `vision.md` and
`risks-and-spikes.md`. barbarosa is a hobby and learning project, an MCP
control-plane server that delegates coding tasks to a pool of fewer than ten
unsupervised `claude -p` sessions on disposable NixOS DigitalOcean droplets,
and returns each result as a git push plus token-usage metrics. No code was
written; the whole session was design discussion and document work.

## What Was Done

### Settled the architecture through discussion

We worked from credential handling up to the full system shape. The
decisions that the docs now rest on:

- **Auth is the personal Max subscription** via `claude setup-token`
  (`CLAUDE_CODE_OAUTH_TOKEN`), chosen over Amazon Bedrock or the first-party
  API for a predictable ~$100/mo cost. The tradeoff we accepted: a single
  long-lived bearer token with no true STS/session semantics. Bedrock with
  IAM Roles Anywhere, or first-party Admin-API ephemeral keys, remain the
  paths if short-lived sessions ever become a hard requirement (see the
  addendum).
- **One token means one rate-limit window.** Every worker authenticates with
  the same Max token, so parallelism is capped by that shared window, not by
  droplet count. A rate-limit governor therefore outranks the pool in value,
  and effective concurrency is likely 2–4, not 10.
- **Topology: thin control plane, stateless workers.** The MCP server holds
  all secrets and a SQLite job store; workers hold nothing durable. MCP tools
  are async (`delegate_task` returns a `job_id`; the caller polls). A job
  result is a pointer (branch or PR URL) plus usage, never the diff itself.
- **Secrets stay off the worker.** They are injected per job over SSH stdin
  so they never touch argv or disk, and the job runs detached (`nohup` or
  `systemd-run --user`) to survive disconnect. Git access uses a per-job
  scoped fine-grained PAT, or a GitHub App installation token for 1-hour
  auto-expiry.
- **Sessions resume and fork** via `--session-id`, `--resume`, and
  `--fork-session`. Portability across the pool depends on a standardized
  `$HOME` and repo path so the transcript JSONL relocates between workers.
- **Validation is dogfooding.** Building barbarosa is itself the workload
  that produces the transcripts and token-burn data barbarosa exists to
  measure.

### Wrote the two documents

`vision.md` covers what barbarosa is, the learning-first motivation, the MVP
as a walking skeleton (one task through one hard-coded VM, detached
`claude -p`, a branch plus `session_id` plus usage returned, and a failed run
that reports its error rather than hanging), the explicit non-goals (pool,
governor, resume/fork all deferred), the dogfooding strategy, and the
single-token rate-limit constraint.

`risks-and-spikes.md` carries seven ranked assumptions (A1–A7) in a register,
five spikes (S1–S5) each mapped to the assumptions it settles, the spike
scope, the exit criteria, and two "boundary, not a spike" sections for agent
blast radius and Terms of Service.

### Ran review passes and applied the clarity standard

I ran the `writing:author` AI-tells pass through a general-purpose subagent,
then a `prose-critic` agent at the user's request. prose-critic reviews
content and structure rather than surface form, and it caught two real gaps
that we folded in: a missing agent-blast-radius risk, and the term "Max" used
before it was defined.

The user then reviewed both docs through inline `<review>` tags across two
rounds. The strongest note was a standing style preference, now saved to
memory: maximum clarity, no filler, and a specific ban on the "not X, it is
Y" antithesis tick. We stripped that tick throughout, cut the clever asides,
turned the crammed "unknowns" prose into the register, renamed the dramatic
heading "The one constraint that shapes everything" to "One token, one rate
limit", and dropped the definition of "spike". The one content fix in the
final round: the spike list had implied the VMs already existed, so we made
the prerequisite explicit. S1, S2, and S5 run laptop-only; S3 and S4 need a
provisioned droplet first.

### Saved memory

Two files under the session's memory store (keyed to the zoo.nix cwd, since
barbarosa has no memory dir of its own): `writing-clarity-over-flourish`
(feedback) and `barbarosa-project` (project context).

## What's Next

- **Run S1 first.** It is the highest-value spike and needs zero
  infrastructure: run several real barbarosa dev tasks by hand with
  `claude -p --output-format json`, record input, output, and cache-read
  tokens, and continue until the rate limit trips. This settles A1 (is
  parallelism token-bound) and A2 (does a real task fit the allowance). A
  small capture harness was offered but not built; the user has not yet
  chosen a manual run versus a harness.
- **Run S2 and S5 alongside S1.** Both are also laptop-only. S2 exhausts the
  window to capture the reset signal the governor will read; S5 parses a real
  transcript from S1 into usage metrics.
- **Then provision a minimal NixOS droplet.** It is the prerequisite that
  unblocks S3 (session portability) and S4 (credential injection). S3 needs
  two `$HOME` environments, which can be two droplets or two users on one
  box.

## Gaps

- Both docs are draft and pre-code. The numbers in the A1/A2 "if it's wrong"
  cells ("effective concurrency stays low", "saturates within the hour") are
  placeholders that S1 will replace with measured values.
- No git repo is initialized in `~/Projects/self/barbarosa` yet; the
  directory holds only `docs/`. Worth a `git init` before more artifacts
  accumulate.
- The Terms-of-Service boundary is unresolved by design. Unsupervised
  automation on a personal Max plan is a policy gray area; the doc records
  the posture (single-user, hobby-scale) and the tripwires (always-on
  saturation, multiple accounts, output consumed by others), but no
  authoritative confirmation was sought this session.
- Artifacts #3 and #4 (the job state model and the MCP tool contract) are
  deliberately deferred until the spikes report measured behavior.

## Addendum: the auth decision and its alternatives

The auth choice drove much of the design, so the reasoning is worth keeping.
The Claude backend determines whether short-lived credentials are even
possible:

- **Amazon Bedrock** (`CLAUDE_CODE_USE_BEDROCK=1`) authenticates through the
  AWS credential chain, so IAM Roles Anywhere on a non-AWS droplet yields
  rotating STS credentials with no static key at rest. This is the only path
  to a genuine session credential, and the recommendation if that property
  ever becomes mandatory.
- **First-party API** keys have no TTL, but the Admin API can mint and revoke
  keys programmatically, simulating sessions by issuing an ephemeral key per
  job from a control plane that holds the admin key off the worker.
- **Max subscription** (the chosen path) has no session mechanism at all: one
  ~1-year OAuth token from `claude setup-token`. It wins on predictable cost,
  and the security model compensates by keeping the token on the control
  plane and injecting it per job. On cost, Bedrock is metered and usually
  more expensive than Max for heavy Claude Code use; a substantial task runs
  roughly $0.50–$3 on Sonnet or $3–$15+ on Opus, so a busy pool could reach
  hundreds to thousands per month against Max's flat cap.

## Skills and meta

### Skills used

- `writing:author` — drafted both design docs — produced `vision.md` and
  `risks-and-spikes.md`.
- AI-writing-tells subagent (the `writing:author` final pass, run as
  general-purpose) — form review of both docs — applied targeted de-tick
  fixes.
- `prose-critic` agent — content and structure review of both docs — flagged
  a missing blast-radius risk and the undefined "Max" term, both folded in.
- `writing:handoff` — this note.

### Steering

- **prose-critic mismatch.** The user asked for `prose-critic` expecting a
  form/prose pass; it is a content and structure critic and reviewed
  substance instead. The form pass is the `writing:author` AI-tells step,
  which had already run. Lesson: state up front which tool does form (the
  tells pass) versus content (prose-critic) before invoking, so the user
  picks the right one.
- **"not X, it is Y" tick survived `writing:author`.** Both docs first
  shipped riddled with the negative-antithesis tick, and the user flagged it
  twice ("doesn't the writing skill avoid this?"). The AI-tells reference
  lists negative parallelism, but drafting overused it and the first fix pass
  under-applied the correction. Candidate skill fix: `writing:author` should
  suppress the "not X, it is Y" construction while drafting, not only flag it
  in the final pass.
- **prose-critic edits crossed into content.** Its findings added a new risk
  section and a DoD failure requirement; the user noted those were authorial
  content decisions, not prose polish, and had me separate them. Lesson: when
  applying a content critic's findings, split form and accuracy fixes (apply)
  from substantive additions (surface for the author to decide).

### Meta

- The user reviews by embedding inline `<review>` tags in the document and
  asking for another pass. It is an effective loop worth treating as a
  first-class review mode.
- The user's clarity preference (maximum clarity, no filler, ban the
  antithesis tick) was saved as the `writing-clarity-over-flourish` feedback
  memory — a candidate to fold into `writing:author` or a personal rule
  rather than relearn it each session.
