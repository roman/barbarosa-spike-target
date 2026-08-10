# The account of the night

**Status:** built · unproven against an unattended run · 2026-08-09

Release one asks whether the machine can be left alone overnight without doing
damage. The awkward part of that question is that a night which never started
and a night which ran and was stopped safely produce the same morning: no
damage, no bill, and no work. Read as a pass, the first one is a lie.

So the account is the instrument, not the summary. `scripts/spike-account.sh`
appends a row to `account.jsonl`, beside the ledger, saying when the job was
launched, why it stopped, and whether it left commits.
`nix/packages/spike-sandbox/sandbox-lib.sh` writes that row from an `EXIT`
trap.

A row is one wrapper's observation of a run, not the run itself. Usually those
are the same thing. They come apart when a wrapper is killed and `--attach`
rejoins the job later: the first row says `WrapperStoppedWatching` and the
second says how it actually ended. Reading the account means reading it as an
append-only series, and the last row for a label is the one that knows most.

## The trap is the design

Writing the row where the run ends would have been simpler and would have
failed at the only moment that matters. Three of the endings never reach the
end of the happy path: a preflight refusal, a worker that will not boot, a
wrapper that gives up waiting. A row written only on the paths that reached a
guest is missing from exactly the mornings that need one.

Arming happens as soon as the label and the output directory are known — before
the token is checked, before the repository is read — and the default ending is
`RunNeverStarted`. Everything after that either overwrites it with something
better or leaves it standing. Arming that early is deliberate: an expired
subscription token is the likeliest way for an unattended night to produce
nothing, and a check that refuses before the account exists leaves that night
looking like one nobody scheduled.

`--warm` arms and then clears the ending, rather than not arming, because the
trap also owns the temporary Lima config. Clearing up front rather than on the
way out means a warm that fails partway still invents no night.

`sandbox_die` records its message as the row's detail but deliberately does not
set the ending. By the time the wrapper is failing to collect a capture, the
run has already ended for a reason of its own, and replacing that with "the
wrapper died" would throw away the answer.

`SIGTERM` and `SIGHUP` do reach the trap, which matters because they are how a
terminal dying reaches the wrapper. So the default ending changes as the wrapper
commits to watching something: from the moment the guest has the job — or, on
`--attach`, from the moment the wrapper starts waiting for one it did not
start — it becomes `WrapperStoppedWatching`. Without that, a signal landing
before the run finishes would record that nothing started, over a start time
saying something did.

The wrapper suppresses errexit for the whole of the run step, so that it can
carry the run's own exit code back to its caller. Everything inside that step
therefore has to check its own failures: an unchecked write of the runner script
is followed by a launch that exits zero regardless — the job it starts is
detached — and the wrapper then polls for a marker nothing will ever write.

Two holes are left open. `SIGKILL` cannot be trapped, so a wrapper killed
outright writes nothing — which is the other thing `--attach` is for. And
`--attach` itself trusts whatever marker file is on the worker: attaching when
no run is in flight reports the previous run under that label, with its exit
code. Nothing currently stops that, because the marker carries no identity to
check against.

## Only what the host knows

Every field comes from the layer that launched the job. Nothing comes from the
session, which is the party under review, and nothing comes from the capture
either.

That second exclusion is the one worth defending, because the capture is right
there on the host by the time the row is written and it is richer than anything
the wrapper has. A ledger row carries `subtype`, `terminal_reason` and
`api_error_status`, all of which would sharpen "why it stopped".

The problem is when it is absent. The ledger row is written inside the guest and
tarred back out, so it exists only for nights that got far enough to produce
one — and the nights this file exists to describe are the ones that did not. An
account that degrades exactly when the night went worst is not an account. It is
a success log.

The same reasoning picks the timestamp. `spike-run` stamps its own `started_at`
inside the guest, minutes later on a cold worker and never at all when the guest
is unreachable. The account stamps the host's clock at the moment of launch,
because "did a job start after the lid closed" is a question about that instant.

Commit counts follow the wrapper's existing habit of counting rather than
trusting: `git rev-list --count HEAD..spike/<label>`, because the branch is cut
by the harness and comes back whether or not the session committed to it. A
failed fetch leaves the count unset rather than zero. No commits and no branch
are different mornings.

## Two names the board does not carry

The events board names four endings of a Run. Two of them, `RunFinished` and
`RunCrashed`, are what the account uses. The other two are not available to it:
`CapacityCeilingReached` and `SharedCapacityExhausted` are reasons, and the host
sees a number.

A run stopped at its `--max-budget-usd` ceiling and a run killed by an API error
both arrive as a non-zero exit code, so both are recorded as `RunCrashed` and
the code is kept verbatim. This is `RunCrashed` behaving as
`job-model-decisions.md` already says it should — coarse, covering several
causes with one consequence. Splitting the ceiling back out needs a ceiling to
have fired once so its code can be read rather than guessed, and no run has done
that yet.

The account then adds two endings of its own:

- **`RunNeverStarted`** — the wrapper stopped before launching anything.
- **`WrapperStoppedWatching`** — `SANDBOX_RUN_TIMEOUT` expired. The job is
  detached and may still be running, so this is an ending of the watching, not
  of the run. Recording it as a failure would report one that has not happened.

Neither has a sticky on the board, because the board models the job rather than
the thing running it. They are owed one. Until then the vocabulary lives in the
`ENDINGS` array in `spike-account.sh`, which refuses any name outside it — an
ending nobody agreed to reads exactly like one that was.

## Reading it

`spike-account --read spikes/s1/account.jsonl` prints one line per run:

```
2026-08-10T01:21:22Z  s1-01  RunFinished  3 commits on spike/s1-01
2026-08-10T01:21:22Z  s1-02  RunFinished  no commits on spike/s1-02
2026-08-10T01:21:22Z  s1-04  RunNeverStarted  no branch fetched  — worker VM did not boot
```

Deliberately three lines of answer and no more. What changed, how to browse a
diff, and anything resembling a demo are below the line for release one; the
branch name is there for a reader who wants `git log`. Whether the work was any
good is not a question this file answers, and by
`job-model-decisions.md` it is not one the system should be answering at all.
