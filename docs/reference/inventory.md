# Repository inventory

`scripts/spike-audit.sh` — checks a live worker for the injected credential's presence
`scripts/spike-window-cache.sh` — caches spike-window snapshots; stays under the endpoint rate limit
`scripts/spike-run.test.sh` — test suite for spike-run.sh
`scripts/spike-report.sh` — prints a plain-text summary table of a spike ledger
`scripts/spike-settle.test.sh` — test suite for spike-settle.sh
`scripts/spike-window-cache.test.sh` — test suite for spike-window-cache.sh
`scripts/spike-run.sh` — runs one headless claude -p task; appends a ledger row
`scripts/spike-usage.sh` — parses a Claude Code transcript into token usage numbers
`scripts/spike-window.test.sh` — test suite for spike-window.sh
`scripts/spike-batch.sh` — runs one task under N labels at once; reports overlap
`scripts/spike-audit.test.sh` — test suite for spike-audit.sh
`scripts/spike-window.sh` — reads how much of the subscription's rate windows is spent
`scripts/spike-settle.sh` — polls the usage endpoint on an interval; records the series
`nix/lib/lima.nix` — pins Lima with guest agents for sandbox and devenv
`nix/devenvs/default.nix` — developer shell with Lima, jq, nil, qemu, and git hooks
`nix/modules/nixos/worker.nix` — NixOS worker module, platform-neutral: claude-code, git, jq, ripgrep, flakes
`nix/modules/nixos/worker-lima.nix` — the worker module plus nixos-lima's guest module
`nix/modules/nixos/worker-digitalocean.nix` — the worker module plus the unprivileged account a droplet session runs as
`nix/packages/spike-run/default.nix` — Nix package for spike-run.sh with runtime dependencies
`nix/packages/spike-sandbox/default.nix` — Nix package: runs one spike task on a Lima VM or a DigitalOcean droplet
`nix/packages/spike-report/default.nix` — Nix package for spike-report.sh
`nix/packages/spike-batch/default.nix` — Nix package for spike-batch.sh
`nix/packages/spike-settle/default.nix` — Nix package for spike-settle.sh
`nix/packages/spike-usage/default.nix` — Nix package for spike-usage.sh
`nix/packages/spike-window/default.nix` — Nix package for spike-window.sh
`nix/packages/spike-window-cache/default.nix` — Nix package for spike-window-cache.sh
`nix/packages/worker-vm-image.nix` — builds the qcow2 NixOS image for Lima worker VMs
`nix/packages/worker-host-key-test.nix` — boots the droplet worker in a VM and checks sshd serves the host key it was given
`docs/handoffs/2026-07-25-1756-barbarosa-design-docs-and-spike-plan.md` — handoff: vision and risk docs written, S1 unblocked
`docs/spikes/s1-burn-and-ceiling.md` — spike S1 protocol, results, and burn-and-ceiling analysis
`docs/product-manager/risks-and-spikes.md` — live register: four risks (RSK1 settled), open assumptions A10–A17, spikes SPK7–SPK13
`docs/product-manager/archive/2026-08-04-risks-and-spikes.md` — archived register: A1–A7 and S1–S5, spike phase closed 2026-08-04
`docs/handoffs/2026-08-03-2335-calibration-measured-and-s4-closed.md` — handoff: 7k output tokens per window point, S4 closed
`docs/handoffs/2026-07-26-0159-spikes-measured-a1-a3-refuted-governor-unblocked.md` — handoff: A1 and A3 refuted, usage endpoint found
`docs/handoffs/2026-08-03-2043-usage-endpoint-rate-limits-its-own-reading.md` — handoff: endpoint rate-limits its own reading; calibration parked
`docs/handoffs/2026-08-04-1115-spike-phase-closed-window-counts-cost.md` — handoff: window charges cost not generation; spike phase closed
`docs/handoffs/2026-08-08-1402-docs-filed-by-role-release-one-sliced.md` — handoff: docs filed by role, release one sliced, RSK/SPK vocabulary
`docs/spikes/tasks/cal-01.md` — task file: implement spike-window-cache.sh (cal-01)
`docs/spikes/tasks/cal-03.md` — task file: produce docs/reference/inventory.md (cal-03)
`docs/spikes/tasks/s1-03.md` — task file: implement spike-run.test.sh (s1-03)
`docs/spikes/tasks/s4-02.md` — task file: implement spike-audit.test.sh (s4-02)
`docs/spikes/tasks/cal-02.md` — task file: implement spike-window-cache.test.sh (cal-02)
`docs/spikes/tasks/s1-02.md` — task file: implement spike-report.sh (s1-02)
`docs/spikes/tasks/s1-01.md` — task file: implement spike-usage.sh (s1-01)
`docs/spikes/tasks/s4-01.md` — task file: write docs/reference/spike-run.md (s4-01)
`docs/spikes/tasks/s1-04.md` — task file: fix double-counting bug in spike-usage.sh (s1-04)
`docs/developer/usage-oracle.md` — documents the oauth/usage endpoint and window calibration results
`docs/developer/worker-vm.md` — documents the Lima NixOS worker VM setup and operation
`docs/README.md` — how the documentation is filed by role, and where to put a new document
`docs/developer/job-model-decisions.md` — the job state model and the containment boundary it rests on
`docs/timeline-1-events.org` — defines each of the twenty-three domain events on the Timeline 1 board
`docs/diagrams/timeline-1-events.puml` — EventStorming board for Timeline 1, the path one job takes
`docs/handoffs/2026-08-08-1705-job-model-stormed-release-one-cut-to-an-experiment.md` — handoff: job model stormed, dispatcher has no home, release one cut to an MVPe
`docs/vision.md` — vision and MVP definition for the barbarosa project
`docs/product-manager/README.md` — what the product-manager directory holds and why it is split from the developer docs
`docs/product-manager/discovery-notes.md` — dated findings (DVRY1–DVRY4) that survived past the sessions that produced them
`docs/product-manager/release-1.md` — release one's target outcome, the three guards, and the build order
`scripts/spike-account.sh` — records why a run stopped and whether it left commits; reads the account back
`scripts/spike-account.test.sh` — test suite for spike-account.sh
`nix/packages/spike-account/default.nix` — Nix package for spike-account.sh
`nix/packages/spike-sandbox/sandbox-lib.test.sh` — test suite for the sandbox wrapper's account rows
`docs/developer/account-of-a-run.md` — why a run's account is written from host facts alone
`scripts/spike-push-token.sh` — mints a short-lived, repository-scoped GitHub push token
`scripts/spike-push-token.test.sh` — test suite for spike-push-token.sh
`nix/packages/spike-push-token/default.nix` — Nix package for spike-push-token.sh
`docs/developer/push-credential.md` — registering the worker's GitHub App, and how its token is minted
`flake.nix` — Nix flake: inputs, packages, devenv, and nixDir wiring
`.gitignore` — excludes Nix build outputs, devenv dirs, and raw spike captures
`docs/spikes/spk6-push-credential.md` — SPK6 evidence: the credential audit and the six refused violations
`docs/spikes/tasks/spk6-01.md` — task file: hold a session open while its credentials are audited (spk6-01)
`docs/handoffs/2026-08-09-2201-blast-radius-settled-and-both-machines-leaving-the-laptop.md` — handoff: RSK1 settled, A8 and A9 closed, both machines moving to DigitalOcean
`nix/packages/worker-do-image.nix` — gzipped qcow2 NixOS image for a DigitalOcean worker droplet
`docs/spikes/spk13-do-worker-boot-proof.md` — SPK13 evidence: the DigitalOcean image boots, runs a session, and holds the credential
`docs/handoffs/2026-08-12-0059-worker-boots-on-digitalocean-and-the-night-becomes-a-run.md` — handoff: the worker boots on DigitalOcean, image hosting moved to R2, the night metaphor retired
`docs/spikes/tasks/spk13-01.md` — task for the droplet dispatch runs: one throwaway commit
`docs/handoffs/2026-08-15-1624-a-session-runs-on-a-droplet-and-the-account-closes.md` — handoff: the provider seam, a session proved on a droplet, the account closed
`docs/handoffs/2026-08-16-0848-the-droplet-makes-itself-and-proves-who-it-is.md` — handoff: the droplet lifecycle scripted, its host key pinned, a VM test added
`scripts/droplet-lib.sh` — creating a droplet, pinning the key it will present, and destroying it
`scripts/droplet-lib.test.sh` — test suite for the droplet primitives
`scripts/secret-lib.sh` — rejects the secret shapes that break the one-line stdin protocol
`scripts/dispatch-lib.sh` — starts a job on an orchestrator droplet and stops needing the laptop
`scripts/dispatch-lib.test.sh` — test suite for what the dispatcher refuses and what it hands over
`nix/packages/spike-dispatch/default.nix` — Nix package for dispatch-lib.sh; no doctl, for the reason spike-sandbox gives
`scripts/orchestrate-lib.sh` — runs one job on a worker from a droplet, pushes the evidence, then deletes that droplet
`scripts/orchestrate-lib.test.sh` — test suite for the orchestrator's decisions
`nix/packages/spike-orchestrate/default.nix` — Nix package for orchestrate-lib.sh; carries doctl, and spike-sandbox without Lima
`docs/spikes/tasks/spk13-06.md` — task for the orchestrator runs: one throwaway commit carrying a timestamp
`docs/developer/known-gaps.md` — a standing record of what is weak in the spike machinery, and what each weakness would cost to close
`docs/handoffs/2026-08-16-2015-a-job-runs-on-machines-that-are-not-the-laptop.md` — handoff: the dispatcher moved to a droplet, the queue cut, four defects only real machines found
