# Operations

## Operational Readiness Checklist
- [ ] On-call ownership defined.
- [ ] SLOs and alert thresholds defined.
- [ ] Dashboards for latency/errors/throughput are live.
- [ ] Runbooks linked for all Sev1/Sev2 alerts.
- [ ] Rollback plan validated.
- [ ] Capacity guardrails documented.

## Deployment Model
Describe the operational runtime model, scheduling, and system deployment architecture.

### Deploy only committed inputs (M-02877)

`just deploy-darwin` builds the working tree, including uncommitted edits.
Generation 341 (2026-10-16) was built from an uncommitted flake.lock update
(nixpkgs 319e4ceb and ten other inputs) with two build fixes, and `main`
lagged it for five days: a deploy from a clean `main` would have downgraded
the machine. Generation 343 (2026-10-23, nixpkgs 5adc5083) came the same way
from a topgrade run, whose "Flake inputs" step ran `just update-darwin`
before the deploy (den#60).

Since plan P6 three parts stop this:
- `scripts/deploy-freshness.sh`, the first step of `just deploy-darwin`,
  refuses a checkout with uncommitted edits to tracked files and lists them.
  To deploy such edits on purpose, run `DEN_DEPLOY_DIRTY=1 just deploy-darwin`.
- topgrade's first step, "Den pull", runs `git pull --ff-only origin main`.
  Its second step deploys. topgrade no longer updates `flake.lock`.
- The flake inputs change only through the nightly bump PR
  (`.github/workflows/bump.yml`, "Flake Input Updates" below). `just
  update-darwin` stays for a manual update in a workspace; its lock goes into
  a PR like any other change. When a bump or CI run validates `decapod`
  (`scripts/bump-flake-inputs.sh`, `scripts/decapod-validate-ci.sh`, and
  `.github/workflows/decapod-validate.yml`), manifest `generated_at`
  normalization checks both `.decapod/managed/.manifest.json` (Decapod 0.183+)
  and legacy `.decapod/managed/specs/.manifest.json` when present, and
  `scripts/bump-flake-inputs.sh` stages `.decapod/managed` alongside
  `AGENTS.md`, `CLAUDE.md`, `CODEX.md`, `GEMINI.md`, `.gitignore`, and
  `README.md`. `scripts/test_topgrade_config.py` evaluates M-02877's rendered
  `programs.topgrade.settings` via `nix eval`, checks every custom command
  with `bash -n`, and verifies M-02877's `Skills` command invokes
  `scripts/topgrade-agent-skills.mjs --allow-unchecked`.

The checkout must also contain `origin/main`. Agents merge through PRs from
workspaces, and nobody pulls the main checkout, so it falls behind. On
2026-10-30 topgrade deployed a main checkout that did not have PRs #52, #64,
#65 and #66 (11 commits). The deploy reported success, and it took Chorus
back from 0.23.0 to 0.21.1 and removed the CodeGraph `exposure = "direct"`.
`scripts/deploy-freshness.sh`, the first step of `just deploy-darwin`, now
stops a deploy from a commit that does not contain `origin/main`, and lists
the missing commits. To recover, commit or stash the local edits, run
`git pull --ff-only`, and deploy again. To deploy an older commit on purpose,
set `DEN_DEPLOY_STALE=1`.

Two deploys must not overlap. On 2026-11-05 agents agreed by chat who would run
the M-02877 switch, and nothing in the tooling stopped a second one. `just
deploy-darwin` now holds `/tmp/den-darwin-switch.lock` (`/usr/bin/lockf -k -t
0`) from the start of `scripts/cask-app-preflight.sh` through the end of
`darwin-rebuild switch`. A second deploy fails at once with exit 75 and `error:
another switch is running`; `pgrep -fl 'darwin-rebuild switch'` shows the
holder. The lock wraps `sh -c`, so `sudo` stays the direct command and the
sudoers rule `darwin-rebuild switch *` still matches.

### Dependency updates

`.github/dependabot.yml` keeps the dependency surfaces that Dependabot
understands current on a weekly schedule. It covers GitHub Actions workflow
pins at `/` (`github-actions`, grouped minor and patch updates), the Dagger CI
Go module at `/.dagger/modules/ci` (`gomod`, grouped `dagger-ci-go`), and
OpenTofu providers at `/terraform/fly-tuwunel` and `/terraform/oracle`
(`opentofu`, grouped `fly-tuwunel-providers` and `oracle-providers`).

Nix flake inputs are deliberately not in Dependabot: `flake.nix` release-tag
pins, `flake.lock`, the Decapod release and config/spec lockstep, and the
"Flake Input Updates" record below are handled by
`.github/workflows/bump.yml` and `scripts/bump-flake-inputs.sh`. A second Nix
updater would race those lockstep changes.

When the bump moves Decapod to a new release, `scripts/bump-flake-inputs.sh`
installs it into a temporary directory and keeps that directory on `PATH`
until the script exits (an `EXIT` trap removes it). The later `agent.init`
digest step and both `decapod validate` runs need that same binary; the bump
of 2026-12-24 (Decapod 0.200.0 -> 0.201.0) failed because the directory was
removed right after `decapod init`.

The bump moves the Decapod tag in `flake.nix` only to the newest
non-draft, non-prerelease release where every file that
`scripts/install-decapod-release.sh` can fetch (`decapod-<arch>-<os>.tar.xz`
and its `.sha256`, for x86_64 and aarch64 on Linux and macOS) is in state
`uploaded` (`NEEDS_ASSETS` in `scripts/bump-flake-inputs.sh`). GitHub attaches
assets one at a time, and a release published before its binaries (v0.201.1
on 2026-12-24) made the `validate` job fail with `curl: (22) ... 404`. Other release-pinned inputs
still follow `releases/latest`.

Dependabot PRs come from `app/dependabot`, which is in the `dagger.toml`
`authors` list, so the Dagger review and automerge path applies once required
checks and review pass. `terraform/` is in `riskyPaths`, so OpenTofu PRs need
a human merge; the GitHub Actions and Go module PRs stay eligible for
automerge.
- Dependabot repair on 2026-12-23: pull request #258 (branch `dependabot/opentofu/terraform/oracle/oracle/oci-10.0.0`, dependency head `b576f849db7fce42f1f7e7d10624ee11e9882ab8`) changed `terraform/oracle/.terraform.lock.hcl`, `terraform/oracle/versions.tf`. The pull request title is "chore(deps): bump oracle/oci from 6.37.0 to 10.0.0 in /terraform/oracle".

`.github/workflows/dependabot-spec-repair.yml` runs on a schedule every 30
minutes and on `workflow_dispatch`. Each merge leaves the other open
Dependabot PRs behind `main` with conflicting repair records, and GitHub
drops many scheduled runs (on 2026-12-23 and 2026-12-24 the schedule fired
once in about five hours, so #258 and #260 stayed `CONFLICTING`). So the
`pr-reviewer-automerge` agent on M-02877 (`modules/M-02877/pr-reviewer.nix`)
dispatches the workflow when it sees a Dependabot PR on den that is
`CONFLICTING`, at most once per pass. Its marker holds `main`'s head and each
conflicting PR's head, so a new merge or push re-arms it, and so does an hour
with nothing changed. The trigger lives there, not in a `push:`
trigger on the workflow, because a workflow edit changes the accepted
repository contract's source inventory and needs a maintainer-approved
policy transition. It runs only the code of `main` in the
`shepherd` environment with `DEN_SHEPHERD_TOKEN` and the locked Decapod
release. `scripts/repair-dependabot-prs.sh` lists open PRs from
`app/dependabot`, skips PRs whose changed files fall outside this allowlist:
- GitHub Actions workflow files in `.github/workflows/`.
- The Dagger CI Go module files `.dagger/modules/ci/go.mod` and
  `.dagger/modules/ci/go.sum`.
- OpenTofu lock files and `.tf` files in `terraform/<provider>/`.

The script fetches the PR branch into a temporary repository and runs no PR
code. If `main` has moved past the branch, the script merges `main` into the
branch with a merge commit. A conflict that is entirely inside
`.decapod/managed` resolves to the `main` side, because the script adds the
repair prose again. A conflict outside `.decapod/managed` stops the repair.
The script skips a branch that already has an authored spec change against
`main` and already contains `main`. If `main` has moved past the branch, the
script validates and pushes the merged branch even when the authored spec
change is already present. For a branch that needs a repair, the script adds a
dated record of the PR, branch and changed dependency files to
the Dependency updates section of `.decapod/managed/specs/OPERATIONS.md`,
refreshes the specs with the locked Decapod, and validates with the same
environment as the pull request workflow. The repair commit changes only
`.decapod/managed`, keeps the dependency commits, and pushes fast-forward to
the PR branch. The push starts the PR checks again. The script never
force-pushes and never bypasses validation.
- Dependabot repair on 2026-12-24: pull request #259 (branch `dependabot/github_actions/cachix/install-nix-action-32.1.1`, dependency head `72c10e003c9e01ede9ecdf0d70be668eea1f8702`) changed `.github/workflows/bump.yml`, `.github/workflows/eval-targets.yml`. The pull request title is "chore(deps): bump cachix/install-nix-action from 31.11.3 to 32.1.1".
- Dependabot repair on 2026-12-24: pull request #260 (branch `dependabot/go_modules/dot-dagger/modules/ci/dagger-ci-go-47589ca341`, dependency head `f9eafabf1d5ccad7fbea0043ea1ee9ec3e3ec151`) changed `.dagger/modules/ci/go.mod`, `.dagger/modules/ci/go.sum`. The pull request title is "chore(deps): bump the dagger-ci-go group in /.dagger/modules/ci with 4 updates".

### Retry of unacquired eval-targets runners

`.github/workflows/retry-unacquired-runner.yml` handles a GitHub runner fault
where a job such as `den/eval-M-02877` on `macos-15` stays queued with
`runner_id: 0`, an empty `runner_name` and no steps until the job is cancelled.
The workflow runs on `workflow_run` completion of `eval-targets`, on
`workflow_dispatch` with a numeric `run_id`, and every 30 minutes. It checks out
only `main`, uses no secret and holds `actions: write`, `contents: read` and
`pull-requests: read`. The concurrency group `retry-unacquired-runner` with
`cancel-in-progress: false` serializes retries.

`scripts/retry-unacquired-runner.py` applies the safety rules before it calls
`POST /repos/{owner}/{repo}/actions/runs/{id}/rerun-failed-jobs`. It requires a
completed `eval-targets` run with conclusion `failure`, `cancelled` or
`timed_out`, at least one non-success or non-skipped job, and every such job
cancelled or failed with `runner_id` 0, an empty `runner_name` and no steps. It
stops at 10 total attempts. It skips closed PRs, fork PRs, stale PR heads,
stale branch tips and runs with a newer `eval-targets` run in the same PR or
ref concurrency group. The schedule sweeps the 30 newest completed retryable
runs through the same checks. Each decision is one JSON log line and no token
appears in the output. To retry one run by hand, run
`gh workflow run retry-unacquired-runner.yml -f run_id=<id>`.

### Home Manager target evaluation

`.github/workflows/eval-targets.yml` evaluates the declared Home Manager
configurations as a matrix without deploying them. The x86_64-linux `deck`
target is evaluated as `homeConfigurations.deck.activationPackage` on
`ubuntu-24.04`, alongside the existing host and module targets. Evaluation
proves the flake output instantiates on CI; it does not contact or change the
Steam Deck, and deployment remains a separate explicit step.

### Decapod store copies
All agents on M-02877 share one Decapod store, `.decapod/data/decapod.db` in
the main checkout. Decapod moves forward with no hold: the nightly bump moves
the `decapod` flake input, and topgrade deploys it. A new release can migrate
the store at its first command. So `scripts/decapod-deploy-backup.sh` runs in
the switch lock, just before `darwin-rebuild switch`. When the deploy changes
the decapod package (Home Manager's package for dktaohan is not on the symlink
path of the installed `decapod`), the script copies the store with SQLite's
online backup. The store opens read-only, so agents can write during the copy.
The copy goes, readable only by the user (umask 077), to
`~/.local/state/den-decapod-backups/<UTC time>-<old>-to-<new>.db`. It must
pass `PRAGMA integrity_check` and have pages, and the newest 5 copies stay.
The deploy stops, and a failed copy is removed, when the evaluation fails or
takes more than 30 minutes (it can fetch the new flake inputs of a bump over
slow Wi-Fi), when it finds no decapod package or more than one, and
when the copy or its check fails. To deploy without the copy on purpose, for
example when the store itself is broken, run
`DEN_SKIP_DECAPOD_BACKUP=1 just deploy-darwin`.

A copy is a rollback point, not a restore. Only the owner restores a copy,
with every agent stopped. The copy is made before `darwin-rebuild switch`
builds, and on a cold cache the build takes minutes. Agents' writes during
the build are not in the copy, so a restore loses them. The supported Decapod backup,
`decapod data database backup`, runs only in a Decapod workspace, so a deploy
cannot use it.

The same deploy also built five uncommitted edits, and their authors are not
known. Each was checked, then committed on 2026-10-30:
- `flake.lock`: the lock of that run's "Flake inputs" step. Nine root inputs
  are newer than on `main` and none is older (nixpkgs `e62746b0`, 2026-10-28).
  The servers no longer read it: they build with
  `--override-input nixpkgs github:NixOS/nixpkgs/nixos-unstable`, so the lock
  feeds M-02877 and CI.
- `secretspec.age`: only `LEGO_GATEWAY_API_KEY` changed. The new value got
  HTTP 200 from the gateway, the committed value got 401, and the
  last-known-good cache already held the new value. So it was a rotation. A
  checkout of the old file restores a revoked key.
- `mcp-agent-mail` is gone from `modules/overlays.nix`, from
  `modules/shared-devtools.nix`, and from the comment in `modules/checks.nix`,
  with the `fastmcp` test override that only it needed. No live agent
  configuration used it. Agents coordinate through pi-messenger.
- `programs.nushell.loadSessionVariables = true` in
  `modules/M-02877/dktaohan.nix`, so nushell gets the Home Manager session
  variables, for example `SIGNET_*`.
- `modules/paphos/hardware.nix` no longer sets `boot.initrd.systemd.enable`.
  nixos-unstable removed the scripted initrd, and the option now fails
  evaluation.

The two fixes from that update, both no-ops once upstream changes:
- Lix: `common-lix.nix` passes `-Dmimalloc=disabled`, which Lix 2.95.4's
  `meson.options` no longer has, so configure stops with 'Unknown option'.
  `modules/M-02877/darwin.nix` filters the flag out.
- atuin 18.23.0: its PTY end-to-end suites time out in the Darwin build
  sandbox. `modules/overlays.nix` skips checks on Darwin only.

### agent-token-dashboard source is private (M-02877)

`modules/overlays.nix` fetches `LEGO/agent-token-dashboard` with
`fetchFromGitHub`. The builder downloads it without credentials, so GitHub
answers 404. That fetch succeeds only while the source is still in the store.
After a garbage collection, any rebuild of the package, such as after a
nixpkgs bump, fails. CI only evaluates, so it does not notice. To restore
the source, download the pinned revision with `gh api
repos/LEGO/agent-token-dashboard/tarball/<rev>` and unpack it to a
directory named `source`. Then run `nix-store --add-fixed --recursive
sha256 source`. The printed path must equal the fixed-output path of the
source derivation. This was done on 2026-11-12.

### azure-cli is a Homebrew cask (M-02877)
On 2026-11-09 Homebrew removed the `azure-cli` formula and shipped it as a
cask. `brew bundle` in activation then failed with 'No available formula with
the name "azure-cli"', which broke every deploy. `modules/M-02877/darwin.nix`
now lists `azure-cli` under `homebrew.casks`, not `homebrew.brews`. The old
formula keg (2.90.0) stays installed, and its `az` link collides with the
cask's binary, so run `brew uninstall --formula azure-cli` once, right before
the first deploy of this change. The Brewfile must contain `cask "azure-cli"`
and no `brew "azure-cli"`.

### Decapod binary name (DecapodLabs/decapod#1582, fixed)
Upstream's `packages.default` is a `makeWrapper` script, `bin/decapod`, that
execs `bin/.decapod-wrapped`. Before the fix, `decapod qa verify` and `decapod
todo done --validated` ran `std::env::current_exe()` under the
`verification_exec` capability, which rejected the name `.decapod-wrapped`, so
plain `decapod validate` reported PROOF_HOOK_FAILED for every done todo. Den #133
worked around that with an overlay that copied the real binary to
`libexec/decapod/decapod`. #1582 is fixed since Decapod 0.134.2, and
a scratch Decapod repository showed that `qa verify` and `todo done --validated`
start the validation child from the plain upstream package with no
`.decapod-wrapped` rejection. So `modules/overlays.nix` again takes
`inputs.decapod.packages.<system>.default` unchanged, and the version, `meta`
and `passthru` are upstream's. Do not add the copy back unless a Decapod release
brings the rejection back.

### Recovering done-but-unverified todos (PROOF_HOOK_FAILED)
Symptom: `decapod validate` reports PROOF_HOOK_FAILED. Some todos are done,
but they have no verification baseline. `decapod qa verify recover --stale
--json` lists these todos.

The recover command runs only when the current validation snapshot passes.
On `main` in the root checkout, validation stops with WORKSPACE_PROTECTION.
So you cannot run recover there. Upstream added the recover path in
DecapodLabs/decapod#1473 (PR #1482, v0.123.3).

Do these steps in order:
1. Add and claim a fresh todo.
2. Run `decapod workspace ensure --branch agent/<agent>/<todo>-<topic>`.
3. In the workspace, run `decapod govern plan approve`.
4. Make a material change to an authored spec, then run
   `decapod rpc --op specs.refresh`.
5. Record a checkpoint with `decapod govern artifacts checkpoint`, stage
   `.decapod/governance.json`, and commit.
6. Run `decapod qa verify recover --json --artifact <todo>=<file> ...`.
   Give one current artifact for each todo. Use a file that the PR of that
   todo changed.
7. If recover changes tracked files, checkpoint and commit them.

Do not prune or reopen a todo to get past the proof gate. Do not weaken a
gate.

Some todos stay `open` after their PR merges. After the merge,
`decapod todo done --validated` fails with STALE_ACCEPTED_BASE, because the
merged branch has no diff. `recover --stale` does not list an open todo. On
2026-12-01 five such todos closed this way (PRs #199, #202, #204 and #207,
#211, #215):
1. In the workspace, run `decapod todo claim --id <todo>`.
2. Run `decapod todo yield --id <todo>`. A plain `todo done` refuses a todo
   that holds an exclusive lease.
3. Run `decapod todo done --id <todo>`. The todo is then `done` with proof
   status CLAIMED.
4. Run `decapod qa verify recover --json --artifact <todo>=<file> ...`. Use
   a current file that the merged PR of that todo changed.

Two more blockers stopped recover in PR #217:
- `todo done` writes the federation node `Proof: Task <todo> completed`
  after the status change. If the process stops before that write, the
  Lineage Hard Gate reports `task.done <todo> missing commitment/decision
  lineage nodes`. Do not stop `todo done` early. Give it more than 60
  seconds. To repair, add a `decision` node with that title and the source
  `event:<todo>`, then link the task commitment node to it with
  `depends_on`. `federation.mutate` needs `verified` trust, so the reserved
  `operator` identity wrote the node. That identity held the work-unit lease
  and ran `decapod workspace ensure` in the workspace first.
- Readiness reported PROOF_PROFILE_RECONCILIATION_REQUIRED. Re-pin
  `reviewed_sources_digest` and approve the transition, as the paragraph about
  `reviewed_sources_digest` above tells. Each new head commit needs a new
  transition ID and a new approval.

To prevent this, run `decapod todo done --validated` in the workspace before
the PR merges. That is before `gh pr merge`, or before you mark the PR ready
for the shepherd.

A claim lease lasts 1,800 seconds by default. CI on den takes about 30
minutes, so the lease can run out before the merge. Run `decapod todo renew
--id <todo> --lease-seconds 7500` right after the claim, before you validate.
7500 is the validation budget that `decapod validate` checks the lease
against (its `VALIDATION_LEASE_TTL_LOW` warning names it). The 7500
seconds (about 2 hours 5 minutes) start at the renew, so they must cover
validation, `todo done --validated` and CI, with a margin for queueing and
retries. The margin after validation is less than two hours. `todo renew --help` documents
`--lease-seconds` with a default of 1800 and a maximum of 86400.

Do not renew or re-claim after validation: a new lease generation cancels
the passing record. The safest order is to run `decapod todo done --id
<todo> --validated` before you push, so that the lease cannot run out before
the todo completes. PRs #243 and #244 used this order. If the lease ran out
and the PR merged, `decapod todo done --id <todo> --validated --commit
<full-candidate-sha>` without claiming again is the documented route. That
route is expected to work but has not been verified on den. The
`AUTHORING_CUSTODY_STALE` hint tells you to re-claim instead.
On 2026-12-11 that re-claim made todo `feat_01m9j9m1bc7atygp` (PR #242)
fail every completion route with `TASK_LIFECYCLE_CUSTODY_CHANGED`
(DecapodLabs/decapod#2390). If `--commit` fails with that error, do this:
1. Add, claim and renew a fresh todo, run `decapod workspace ensure`, and
   commit a material spec change there, as in the PROOF_HOOK_FAILED steps
   above. Recover needs a candidate that passes validation.
2. In the stuck todo's worktree, run `decapod todo claim --id <todo>`, then
   `decapod todo yield --id <todo>`, then a plain `decapod todo done --id
   <todo>`. The todo is now `done` with proof status CLAIMED, and validate
   reports PROOF_HOOK_FAILED in every workspace until step 3 runs.
3. In the fresh workspace, run `decapod qa verify recover --json --artifact
   <todo>=<file>`, with a file that the merged PR changed.
   `decapod qa verify recover --stale --json` must then list nothing.

If `main` moves before the fresh PR merges, rebase it and squash it into one
commit with a new checkpoint. A rebased commit keeps its old checkpoint
digest and fails with `GOVERNANCE_CHECKPOINT_MISSING`. Then run recover
again, because the validation epoch changed.

Recover runs a child `decapod validate`, and it does not show the child
output. Two causes blocked recover on mahakala on 2026-11-28:
- The Guix shell exports `GIT_EXEC_PATH`. Historical proof refuses ambient
  Git overrides, so the child reports `READINESS_BLOCKED`. Run recover with
  `env -u GIT_EXEC_PATH -u GIT_EDITOR -u GIT_SSL_CAINFO`.
- `reviewed_sources_digest` in `.decapod/config.toml` was older than the
  source inventory on `main`. Readiness then reports
  `PROOF_PROFILE_RECONCILIATION_REQUIRED`. A new digest from
  `decapod rpc --op agent.init` (`inventory_digest`) changes the accepted
  contract. The rule `decapod.policy.accepted_repository_contract` then
  needs a maintainer approval, `decapod govern policy approve --id
  <transition-id> --scope repo.pr-readiness.v1` (#1738). An agent must not
  approve its own transition.

On 2026-11-29 the repository owner authorized the transition, and PR #205
merged it. Validate does not print the transition ID while PROOF_HOOK_FAILED
is present. The ID is `repository_profile::repo_policy_transition_id`: the
SHA-256 of the compact JSON array `["repo.pr-readiness.policy-transition.v1",
"repo.pr-readiness.v1", base, head, old sources digest, new sources digest,
old commands digest, new commands digest]`. `base` is the full `origin/main`
SHA and `head` is the full candidate SHA. The `policy.control` zone needs
`core` trust, so the approval ran as the reserved `operator` identity.

Verification proof is bound to the validation epoch and the task custody.
If `main` advances, the epoch changes. If you then run `decapod qa verify
todo` from the root checkout, it marks the todos `blocked`, and
PROOF_HOOK_FAILED returns. `decapod session release` also changes the
custody of a claimed todo. A `validated_commit` proof then fails with
`TASK_LIFECYCLE_CUSTODY_CHANGED`. Recover cannot replace a
`validated_commit` proof plan ("additional proof obligations"). For that todo,
run `decapod qa verify prune <id>` and complete it again with
`decapod todo done --id <id> --validated` in a workspace where validation
passes. Run `decapod qa verify` commands only in an isolated workspace.

### pr-reviewer (M-02877)
`modules/M-02877/pr-reviewer.nix` runs the PR review daemon as the launchd
agent `com.dktaohan.pr-reviewer`, built from the flake that
`worldofgeese/pr-reviewer` ships (den's `pr-reviewer` flake input,
`packages.default`), pinned to its v0.2.8 release (commit 9fdf91b; the
maintained home of the project since the 2026-11 move from
`NicholaiVogel/pr-reviewer`). The input URL names the release tag and
`flake.lock` pins the revision, so den holds no hand-maintained rev, source
hash or `cargoHash`; the flake builds from `Cargo.lock` with the tests off,
because the suite binds loopback sockets that the Nix sandbox refuses. The
build carries no local patches: HTTPS Basic auth for git, review rounds and
stacked PRs are all in the pinned release. v0.2.8 over v0.2.7: a review
whose harness reply holds no review JSON fails instead of being posted
(worldofgeese/pr-reviewer#46). Since v0.2.3 a review session has no tools
(`review_tools = []` in the runtime config), but the `custom_instructions` of
the five LEGO repositories ask the review to load skills and to read the
managed clone. From 2026-11-05 to 2026-11-13 about a quarter of their reviews
were the model's tool calls written as text, which v0.2.7 posted under
"Harness output could not be parsed as structured JSON". Such a review
counted as a review of the head, so the automerge job below could merge on
it. Claude Code hooks were not the cause: with all hooks off, the same prompt
still failed in 4 of 9 runs. v0.2.8 names the session's tools in the prompt,
so the review says what it could not check (14 of 14 runs gave a review). A
reply with no review now fails the work item, and the in-progress comment
says that the review failed; `@pr-reviewer retry` runs it again. The custom
instructions still ask for tools that the session does not have (see
Documentation review below). There are two ways out. Remove those steps, and
review sessions keep no tools. Or set `review_tools = ["Read", "Grep",
"Glob"]` for those repositories. pr-reviewer does not confine these tools to
the clone: a review could read any file that dktaohan can read, including
pr-reviewer's keyfile and `config.toml`. The diff of a pull request is
untrusted input, and a prompt-injected diff could get such a file into a
public review comment. So enable them only for repositories whose authors
you trust. v0.2.7 over v0.2.6: the Nix
build links nixpkgs' sqlite (worldofgeese/pr-reviewer#44). Since the
2026-11-12 nixpkgs bump, nixpkgs' cargo setup hook exports
`LIBSQLITE3_SYS_USE_PKG_CONFIG=1`, which overrides rusqlite's `bundled`
feature. v0.2.6 then failed to link with `library not found for -lsqlite3`.
CI evaluation cannot catch such a build failure, so the local staged
build before activation is the check. v0.2.6 over v0.2.5: a head claim
that a killed daemon left behind no longer blocks a merge (worldofgeese/pr-reviewer#42;
this answers the review thread on den#151). v0.2.5 over v0.2.4: a head claim
(worldofgeese/pr-reviewer#40, issue #36 option 3) keeps two hosts off one head
commit. Before a review cycle the daemon sets a `pending` commit status with
the context `pr-reviewer/claim` and the description `claimed by <host> at
<UTC time>` on the head, and skips a head while another host's claim is under
15 minutes old (it checks again after 2 minutes). It reads its claim back,
backs off when a peer's fresh claim is the latest, and posts a `success`
status `released by <host>` when the cycle ends or fails. So the claim is
`pending` only while a review cycle runs, and a reviewed head ends in
`success`. GitHub statuses never expire, so a daemon that dies inside a cycle
(a kill, a restart, a sleeping machine) would leave a `pending` claim, and the
automerge rule below (every check complete) would wait on it for good. v0.2.6
releases such a claim with the same `success` status: at start, before any
review cycle, it releases a `pending` claim that its own host made, on every
open PR of the declared repos; while it runs, it releases a `pending` claim of
any host older than 15 minutes on a head it already reviewed (it looks at
each reviewed PR about every 15 minutes), and the review engine does the same
when it skips an already-reviewed head. It never touches a peer's claim under
15 minutes old, and with `defaults.dry_run` on it releases nothing. To clear a
stuck claim by hand: `gh api repos/OWNER/REPO/statuses/HEAD_SHA -f state=success
-f context=pr-reviewer/claim -f description="released by hand"`. The claim
needs no setting and no database change. It works only if the daemon's token
can write commit statuses (a peer daemon needs v0.2.5 or later and such a
token for its claims to count); without that the daemon logs `could not set the
head claim` and reviews as v0.2.4 did. The status shows the machine's host name
to anyone who can see the pull request, and the claim is a best-effort guard,
not a lock. Two daemons on one machine would share a host name, and v0.2.6
would then release the other's claims at start, so run one daemon per machine.
v0.2.4 over v0.2.3: peer daemons
(worldofgeese/pr-reviewer#37, #38): `defaults.peer_logins` names other
people's daemons on the same repos, whose reviews, skips and command answers
count as done, and `defaults.standby_delay_secs` makes a standby wait; both
are off unless set, and the database gains the nullable
`work_queue.not_before` column at the first start. v0.2.3 over v0.2.2: a `claude`
review session starts with `--tools <review_tools>` (default none, so no
`Bash`, file reads or edits) and `--strict-mcp-config` (no user-level MCP
servers); auto-fix sessions keep `Read,Grep,Glob,Edit,Write,Bash`; this
configuration sets no `review_tools`, so reviews run with no tools. v0.2.2 over
v0.2.1: `@pr-reviewer fix` works for org members (own comments are skipped only
with a pr-reviewer marker and the daemon's login), `remove` warns about the
settings it discards while `list` and `status` show `auto_fix`, an exclusive
lock on `daemon.lock` allows one daemon and the start-up sweep requeues work
that a dead daemon left claimed, and the opt-in `status_on_no_new_findings`
posts a commit status when a re-review finds nothing new (off unless set in
`[defaults]` or a repo's `review_policy`; this configuration leaves it off).
To move to a newer release, change the tag in the input URL in `flake.nix`, run
`nix flake update pr-reviewer` and deploy; the review rounds and stacked-PR
behavior below are v0.2.2's and unchanged since.

- **Review rounds.** Each posted review is one round. Round 1 is a full
  review. Rounds 2 and 3 to `max_review_cycles` (default 2) check earlier
  findings first. After the limit, new findings go into a "Follow-up notes
  (non-blocking)" section of the review body. They open no thread and do not
  request changes. Only a critical finding still posts inline and can block:
  it must be `blocking`, of a kind in `critical_finding_kinds` (default:
  security, secret_exposure, data_integrity, correctness), carry an
  `evidence_note`, and sit on an added or removed line. A finding whose
  thread is still open is not posted again. When no blocking finding is
  open, the bot dismisses its own earlier `REQUEST_CHANGES`, because it never
  approves. A fix made in another file than the finding's (regenerated code,
  say) leaves the finding open: resolve its thread, and within 2 minutes the
  daemon records that and dismisses the change request, with no new review.
  The settings live in `[defaults]` of the runtime config.toml, and
  a repo can override them in `[repos.review_policy]`. Set
  `max_review_cycles = 0` for the old unlimited behavior.
- **Stacked PRs.** A push that leaves the PR's own change as it was is not
  reviewed again. That covers rebases, `gh stack` cascades, and the retarget
  after a parent merges; `pr-reviewer logs` shows them as
  `skipped:unchanged-diff`. For a PR based on another PR's branch, the prompt
  names the parent and the lower PRs' open findings, and a finding the
  parent already tracks is not repeated on the child. The automerge agent
  skips a PR whose base is not the repo's default branch: a stack is merged
  by hand from its bottom PR.

- **Which repos are reviewed** is the `repos` list in that file. The agent's
  start wrapper runs `pr-reviewer add` for every declared repo missing from
  the runtime config, then `exec`s `pr-reviewer start`. Adding a repo is one
  list entry plus `just deploy-darwin`. Reconciliation is add-only; a
  configured but undeclared repo is logged, not removed. The declared repos
  are LEGO/conference-dashboard, LEGO/devrel-infra,
  LEGO/agentic-engineering-community, LEGO/ai-daily-assistant,
  LEGO/team-friendship-hour, LEGO/argos-panoptes-v2, worldofgeese/pr-reviewer
  and worldofgeese/den.
  worldofgeese/pr-reviewer is the daemon's own repository (dogfooding): it is
  reviewed and automerged under the same policy as the others, and the machine
  runs the pinned release of that repository, so a fix merged there reaches
  the machine only after the pin in the same file moves. worldofgeese/den is
  this configuration repository (added 2026-11-05, approved by Tao): its PRs
  are reviewed and automerged under the same policy, and den's Codex shepherd
  labels a PR `needs-human` when its quota runs out, which the automerge
  skips.
  LEGO/argos-panoptes-v2 was added on 2026-12-11 at Tao's request. Like the
  others it is reviewed and automerged: a PR by worldofgeese, github-actions
  or dependabot merges once reviewed, green and free of open threads.
- **Peer daemon.** sethpjacobs runs a standby pr-reviewer on his Mac for five
  of the declared repos (`standby_delay_secs` 600, the same model, auto-fix
  off), so reviews go on while this Mac is off. This daemon is the primary:
  its runtime config must name `sethpjacobs` in `defaults.peer_logins` and
  leave `standby_delay_secs` at 0 (`pr-reviewer config set`, not Nix). It skips
  a head commit or a command that the peer already handled. A fix request
  stays with this daemon: the peer, with auto-fix off, answers it with
  `repair=off`, which does not stop the repair here. Each daemon dismisses
  only its own change requests; the automerge sets a superseded one aside.
- **PRs opened before a repo was added** are reviewed too: each poll queues
  every open PR whose head SHA has no recorded review, so the first poll after
  registration picks up the existing backlog.
- **Runtime state** (config.toml with the machine-bound encrypted token,
  keyfile, state.db, managed clones) stays in
  `~/Library/Application Support/pr-reviewer` and is mutated only by the CLI.
- **Never start it by hand.** Since v0.2.2 a second `pr-reviewer start`
  fails on the `daemon.lock` lock instead of double-reviewing every PR, but
  launchd still owns the process. Restart with `launchctl kickstart -k gui/$UID/com.dktaohan.pr-reviewer`.
- **Health**: `launchctl print gui/$UID/com.dktaohan.pr-reviewer` (state,
  last exit), `pr-reviewer status` (heartbeat, queue, rate limit), log at
  `~/Library/Logs/pr-reviewer.log`.
- **Gateway auth** uses a dedicated key file,
  `~/Library/Application Support/pr-reviewer/gateway.key` (0600), via a
  `claude` shim on the agent's PATH that adds `--settings` with an
  `apiKeyHelper` reading that file. It must not use the interactive
  secretspec helper: the Secure Enclave key only works while the Mac is
  unlocked, so reviews started under a locked screen failed. The wrapper
  refuses to start if the key file is missing.
- The agent needs `/usr/sbin` (ioreg) and `USER` in its environment: both
  feed the machine key that decrypts the GitHub token, and their absence
  fails only under launchd, never in an interactive shell.
- **Restart only while idle.** A restart during a review leaves that item
  `claimed` with no worker, and recovering it skips the review
  (NicholaiVogel/pr-reviewer#26, #27). Before `launchctl kickstart -k`, wait
  until the daemon has no child processes and `work_queue` has no `claimed`
  rows. If a PR was stranded anyway, `pr-reviewer review owner/repo#N --force`
  reviews it.

#### Automerge
The launchd agent `com.dktaohan.pr-reviewer-automerge`, defined in the same
file, merges a PR in the declared repos once pr-reviewer has reviewed its
current head. It merges as the gh identity, for two reasons. pr-reviewer never
approves, so GitHub auto-merge cannot key on its reviews. A merge made with a
workflow's `GITHUB_TOKEN` would not start the deploys on main.

The agent runs every 120 s. It merges a PR only when all of these hold:
- The PR is not a draft and has no `hold`, `do-not-merge` or `needs-human` label.
- The author is worldofgeese, `app/github-actions` or `app/dependabot`.
  Teammates' PRs stay manual.
- `pr-reviewer queue list` has a completed `review_pr` task at the PR's
  current head SHA, or a trusted account posted a pr-reviewer review (one
  with pr-reviewer's review metadata) of that head. The trusted accounts are
  worldofgeese and the daemon's `defaults.peer_logins`, read from the runtime
  config once per pass; a list that cannot be read counts as none. A head
  that the daemon skipped because a peer reviewed it is a completed task too.
- No review thread is unresolved, and no review requests changes. A
  pr-reviewer change request from one trusted account is set aside once
  another trusted account approved or only commented on a later commit of the
  PR, because a daemon dismisses only its own change requests and skips a head
  that its peer reviewed. "Later" is the order of the PR's commits, which the
  agent reads with one more GraphQL query per pass, only for a repo where
  GitHub reports a change request; a request on a commit that a force-push
  removed goes by time. A change request on the head itself is never set
  aside: a review that started before a push can land later for an older
  commit. The agent logs each one it sets aside. A person's change request
  still blocks.
- Every check is complete with SUCCESS, SKIPPED or NEUTRAL. A PR with no
  checks also qualifies. The `pr-reviewer/claim` status counts like any other
  check: it is `pending` during a review cycle, `success` once released, and
  v0.2.6 releases a stale one (see the pr-reviewer section). The agent does
  not special-case it.
- Only the newest run of each check counts, grouped by check name and
  workflow. So a run that a concurrency group cancelled does not block once a
  newer run of the same check has superseded it, and the agent logs the
  entries it set aside. A cancelled run with no newer run still blocks. On
  2026-10-09, devrel-infra#330 was stuck behind a superseded `guides` run.
- GitHub reports the PR as MERGEABLE.
- The description has no "Before you merge" steps. The bump/signet PR asks for
  a restore drill first, so it stays manual, and so does any PR like it.

It runs `gh pr merge --match-head-commit <sha> --delete-branch`. The method
comes from the repo's settings, read once per pass: a merge commit where the
repo allows one, else squash, else rebase. LEGO/agentic-engineering-community
always squashes. On 2026-10-09 a fixed `--merge` failed on
LEGO/conference-dashboard, which allows only squash and rebase. A
failed merge is remembered per head SHA in `~/.local/state/pr-reviewer-automerge`
and is tried again only after a new push.

The log is `~/Library/Logs/pr-reviewer-automerge.log`. It gets one line per
merge, and one per change of skip reason. `PR_AUTOMERGE_DRY_RUN=1` runs a pass
that only logs. To hold a PR, label it `hold`. A `needs-human` label holds it too. To stop merging, run
`launchctl bootout gui/$UID/com.dktaohan.pr-reviewer-automerge`.

#### Live end-to-end test
The private repo `worldofgeese/pr-reviewer-livetest` is a test target that
notifies nobody else. It is deliberately *not* in the declared list.
1. `pr-reviewer add worldofgeese/pr-reviewer-livetest`. This exercises the
   HTTPS managed clone. Then restart while idle (above).
2. Open a PR containing a planted bug. Expect a review within the poll interval
   plus review time: 89 s on 2026-10-01, with all three planted bugs found.
3. Push a fix. Expect a follow-up review that marks the findings addressed
   (52 s on 2026-10-01).
4. Close the PR, `pr-reviewer remove worldofgeese/pr-reviewer-livetest
   --purge`, and restart while idle.
For the locked-screen case, lock the Mac between steps 2 and 3. The review
must still post, because the harness never touches the Secure Enclave key.

#### Documentation review
pr-reviewer reviews documentation changes. It does not skip them. Two values
in the runtime configuration file `config.toml` control this. Nix does not
write them.
1. `defaults.skip_docs_only` is `false`. Set it with
   `pr-reviewer config set defaults.skip_docs_only false`.
2. Each `[[repos]]` entry has a `custom_instructions` value. The CLI cannot
   set a value in one repo entry, so you edit `config.toml` by hand. Keep a
   copy of the file first. Then restart the daemon while it is idle.

The instructions tell the reviewer to load four skills from
`~/.claude/skills`: simple-english, rewrite-slop, diataxis and
technical-writer. They also give the path of the managed clone of the repo.
The reviewer runs in an empty temporary directory. Without the path, it cannot
read the source, so it cannot compare the text with the code.
Since pr-reviewer v0.2.3 a review session has no tools (`review_tools = []`),
so the reviewer can load no skill and read no file of the clone. From v0.2.8
the prompt says so, and the review names what it could not check. The
pr-reviewer section above gives the two ways out.

A repo that you add, or that the launchd wrapper adds, has no instructions.
Copy the value from another entry and change the clone path in it.

Prose findings are suggestions. In the live test on 2026-10-02, before
v0.2.3 removed the tools, a page
described a function that did not exist on the default branch. The reviewer
found it, but posted a comment and did not request changes.

### Chorus pi daemon and team integrations (M-02877)

Team Signet, Chorus and tfh have no load balancer or DNS name. Each is reached
only through an IAM-authenticated Systems Manager tunnel, so each has a
KeepAlive launchd agent. All three come from `mkSsmTunnel` in
`modules/M-02877/darwin.nix` and log to `~/.local/state/<name>.log`:

| agent | local URL | Session document | probe |
|---|---|---|---|
| `signet-team-tunnel` | `http://127.0.0.1:3860` | `Signet-production-Daemon` | `/health/ready`, needs a 2xx |
| `chorus-team-tunnel` | `http://127.0.0.1:3870` (MCP at `/api/mcp`) | `Chorus-production-App` | `/api/health`, needs a 2xx |
| `tfh-tunnel` | `http://127.0.0.1:3880` | `Tfh-production-App` | `/healthz`, any HTTP status |

Chorus and tfh moved there in LEGO/devrel-infra#279 and #280 (2026-10-07). Both
had internet-facing ALBs that admitted `0.0.0.0/0`; the `*.devrel.internal.lego`
names hid them but did not protect them, and Chorus's served the login page and
MCP API from off the LEGO network. Chorus's `NEXTAUTH_URL` is
`http://127.0.0.1:3870`, so its web login works only on that port. tfh's probe
accepts any status because every tfh route that serves content reads state from
S3 and takes 3 to 17 seconds; `/healthz` answers 404 at once. Port 3890 belongs
to FastHawk's local `ci:signet` dev service (devrel-infra#277).

Each tunnel agent is also a watchdog. It requests its probe path
through the tunnel every minute; after two misses in a row it
ends the SSM session and launchd reconnects to the current task. On
2026-10-06 a session stayed up and kept the port bound while every request
through it hung, so agents lost team memory without any error until the agent
was restarted by hand.

A pi session that starts while a tunnel reconnects loses that service for the
session. A deploy restarts each tunnel agent whose script changed, and a
network change breaks every open session. The watchdog then needs up to two
minutes to see the break, and a new session about 80 seconds. On 2026-10-30 a
pi session started inside that window, after a deploy and a Wi-Fi change.
Signet's extension warned "SignetAI daemon not running", and chorus-pi
injected "Chorus: connection failed". Signet recovers by itself, because each
Signet tool checks the daemon again at each call. pi's MCP client does not
connect a server again after a failed first connection, so the session has no
Chorus tools. When `curl -fsS http://127.0.0.1:3870/api/health` answers, run
`/mcp reconnect chorus` in the session, or start a new session. chorus-pi's
check-in runs only at session start.
The launchd agent `com.dktaohan.chorus-pi-daemon` runs `chorus daemon --agent
pi --cwd ~/projects`. Chorus wakes a headless `pi --mode rpc` in `~/projects`
when work is assigned to the agent; that pi has this user's file access there,
which is why the served set is one directory. Log:
`~/.local/state/chorus-pi-daemon.log`.

- Credentials. The Secure Enclave identity behind secretspec refuses to
  decrypt while the screen is locked (`errSecInteractionNotAllowed`, -25308).
  The daemon therefore caches `CHORUS_API_KEY` in
  `~/.local/state/chorus-api-key.cache` (0600) after each good read and uses
  the cache when secretspec fails, as the gateway `keyCommand` already does.
  The first start must happen while the Mac is unlocked.
- Versions. Server, client and `chorus-pi` are all 0.24.0. The server moved
  to it in LEGO/devrel-infra#711 (deployed 2026-11-11 at 10:35Z; CI's deploy
  job reported "deployed production and verified it live"), and devrel-infra
  pins it in `projects/aws-chorus/sst.config.ts`. 0.24.0 has four migrations:
  three new tables, two new columns (`DaemonExecution.sessionId` with a
  default, `Task.ideaUuid` nullable), and one unique-index swap on
  `DaemonExecution`. An image rollback to 0.23.0 keeps the new schema and
  needs the old key back: `CREATE UNIQUE INDEX
  "DaemonExecution_connectionUuid_entityType_entityUuid_key" ON
  "DaemonExecution"("connectionUuid","entityType","entityUuid");`. Otherwise
  use Aurora point-in-time recovery to before the deploy. v0.21.0 added private projects with a
  schema migration. devrel-infra's nightly release job opens a PR for each
  new server release. Keep `chorusVersion` in step with it: 0.21.1 is the
  first client release with pi's built-in MCP, so never downgrade the client
  to match an older server. 0.22.1 gives pi sub-agents their role-scoped
  Chorus tools again (Chorus#608) and makes the daemon retry a failed wake
  delivery (Chorus#609). 0.23.0 adds the submit gate (`CHORUS_SUBMIT_GATE`,
  INTERFACES.md).
- A server deploy replaces the ECS task, which ends the `chorus-team-tunnel`
  SSM session. The tunnel then waits for valid AWS credentials
  (`aws sts get-caller-identity`) before it reconnects, so after a deploy with
  expired credentials, local Chorus is down until `saml2aws login` succeeds.
  That happened after the 0.24.0 deploy on 2026-11-11.
- The Chorus CLI is an npm global (`~/.local/bin/chorus`), installed and pinned
  by activation because the package is the whole Chorus server app. The CLI is
  a `#!/usr/bin/env node` script and the activation PATH has no Node, so the
  version check runs it with Node on PATH. Until 2026-10-08 the check always
  failed, and every switch reinstalled all 795 packages.
- Shells and `chorus-pi-daemon` get the key from `chorus-api-key`: secretspec,
  else the last-known-good cache. See ARCHITECTURE.md, Chorus Key Lookup.

Lessons from the first deploy (2026-10-06):
- pi 0.99.2 from llm-agents shipped without its codemode worker
  (numtide/llm-agents.nix#10128), so every codemode MCP call failed and chorus
  tools were unreachable. llm-agents after d47e048 (pi 1.0.4) embeds it; the
  flake.lock that topgrade produced is committed with that fix.
- The shell's Chorus key lookup ran `secretspec get` without `-f`, so it only
  worked in shells started inside this repo. It now names the project file.
- The daemon's browse root defaulted to `$HOME`, listing every directory name
  under it to the team server; it is now `~/projects`, like the served set.
- topgrade's deploy can fail on a flaky upstream test while it builds what
  Hydra has not cached (python3.14-fastmcp 3.4.7,
  `test_ping_task_cancelled_on_disconnect`). Rebuild that derivation once
  before suspecting the configuration.

Personal-first Signet (since 2026-11-04, the owner's decision to capture every
memory in the personal Signet): every Signet client on M-02877 uses the
personal daemon on 3850, whatever the repository. This reverses the
2026-10-06 move of all clients to the team pool; the memories exported then to
`~/signet-handover/` stay there. The team pool is reached by:

- the `signet-auto-curator` launchd agent (`modules/M-02877/agent-integrations.nix`).
  Every 600 s (`StartInterval`, no `RunAtLoad`) it runs
  `~/projects/devrel-infra/projects/aws-signet/tools/memory-curator/auto.py`
  (`./run auto`), which publishes team-level personal memories to the team pool
  and mirrors the pool back into the personal Signet, so one daemon serves
  recall. `CURATOR_PERSONAL` lists the repositories and machines whose notes
  never become team facts. The log is `~/.local/state/signet-auto-curator.log`.
  devrel-infra is internal and this flake is public, so the script cannot be a
  flake input; it runs from the main clone. Until the devrel-infra pull requests
  that add `auto.py` merge and that clone updates, each run fails harmlessly.
- a shell with `SIGNET_STORE=team` exported (see `_signet_store`).

Gateway shim key (since 2026-11-04): `com.dktaohan.signet-gateway-shim` takes
its key from `gateway.keyCommand`, the command pi uses, not from a copy in
Signet's secret store. That copy went stale and the shim answered 401 "Invalid
authentication" until the current key was stored there by hand. The shim reads
the key once, at start: after a rotation, run
`launchctl kickstart -k gui/$(id -u)/com.dktaohan.signet-gateway-shim`.

The team pool needs the `SIGNET_*` session variables in every shell. A long-lived
multiplexer server (previously `herdr`, now Superlogical `Rex`) passes its own
server environment into new blocks, `__HM_SESS_VARS_SOURCED` included, so Home
Manager's source-once guard skipped every variable added since the server started.
`programs.zsh.envExtra` (`modules/M-02877/dktaohan.nix`) loads
`hm-session-vars.sh` once per `REX_BLOCK` (replacing the earlier `HERDR_PANE_ID`
guard). A pi started before that keeps its old environment: start it again in a
new block.

The live personal daemon still reported 0.238.0 on 2026-11-10. The source
selected the digest-pinned 1.0.1 security release, and now selects `:latest`.
A tag or pin change alone does not update
an existing container: `podman container exists signet` skips creation.
The host CLI is exported from that container, so both versions move together.

The 1.0.0 image passed an isolated architecture probe and a migration rehearsal
on a private workspace copy. Readiness, SQLite integrity, tracked table counts,
and memory content, scope, provenance, and tags were preserved. The verified
backup remained unchanged. That rehearsal is not a completed live upgrade.

Signet 1.0.1 was published later on 2026-11-10. It fixes source-import file
access, cross-agent memory access, cross-site writes, session permissions,
and connector file modes. A fresh rehearsal from the original private backup
passed with 1.0.1: readiness returned 200, a foreign-origin write returned 403,
memory content and scope stayed identical, and SQLite integrity passed. The
backup stayed unchanged and the test container was removed. Deploy that
security release rather than the superseded 1.0.0 candidate. Run `signet sync`
after the live upgrade and verify the affected connector modes.

`signet sync` 1.0.1 also rewrites other harness files (signetai#2220).
On 2026-11-11 it removed six hook groups from `~/.claude/settings.json`:
the RTK and Caveman `Bash` hooks, Adrafinil, and the herdr session hook. It
wrote a bare `signet` into the Claude hooks. A Claude Code started by
launchd, such as pr-reviewer's harness, then printed `signet: command not
found` into its review output. In `~/.codex/hooks.json` and the Gemini MCP
entry, it wrote the container path `/app/bin/signet` and an inline
`SIGNET_API_KEY`. On 2026-11-12 these were repaired from the 2026-11-10
backup. Each `signet` command now runs `PATH="/opt/homebrew/bin:$PATH"
~/.local/bin/signet`, the exported Distrobox wrapper, and the inline keys
are gone. Before any later `signet sync`, back up those three files.
Afterwards, compare each file with its backup.

For the live migration:
1. Coordinate a quiet window for Signet clients. Record the old image, container,
   job definition, and private workspace backup. Verify that backup first.
2. Boot out `com.dktaohan.signet-container`. Rename the existing container to a
   unique rollback name, for example `podman rename signet signet-before-1.0.1`.
   Then stop that renamed container with `podman stop --time 30 signet-before-1.0.1`.
   Renaming prevents the exported CLI from restarting the old `signet` name.
3. With the old daemon stopped, preserve the final private workspace state.
   Keep the original container and data backup until verification passes.
4. Deploy the reviewed image pin. Let activation start the installed job, or
   bootstrap it if it remains unloaded. The `signet` name is now free, so the
   job creates the new container. Initial Distrobox setup can take several minutes.
5. Verify the live version, workspace, readiness, scoped recall, inference,
   connector behavior, and personal/team boundary. Refresh the Pi connector
   only through Signet's supported command and preserve private file modes.

Rollback requires more than the old container. Stop the new job and container,
preserve the failed container and upgraded workspace for inspection, and free
the `signet` name. Restore `~/.agents` from the verified pre-migration backup
while clients are stopped. Rename the old container back to `signet`, then
bootstrap the job and verify the restored version and data. Do not start the
old binary against a database that the new release migrated.

On 2026-10-30 launchd had started the agent 277 times since its last load,
about every 10 s, and each run ended with "Another daemon instance is already
running". The daemon that
held the lock belonged to an earlier job. When launchd stops a job, it ends
the host's distrobox-enter, and the daemon in the container lives on. So the
script now stops the container when 3850 answers before the job starts its
daemon. Each run of that loop also ran `podman info`, and one failed call
stopped and started the VM. The script now retries `podman info` for 30 s
before a VM cycle (den#59).

The agent carries `AbandonProcessGroup`. When its script has started the
podman VM, vfkit and gvproxy keep the job's process group. On 2026-10-08,
without that key, the bootout in step 1 stopped the VM, and the Gas City
container with it.

Activation snippets run with Home Manager's activation PATH only: bash,
coreutils, diffutils, findutils, gettext, grep, sed, jq and ncurses. Neither
`/usr/bin` nor the user profile is on it, so `awk` and every other tool must be
named by store path. The first deploy of the pi integrations (den#27) stopped at
`awk: command not found` because the snippets were tested with a login shell's
PATH. Test a new snippet with `env -i PATH=<the PATH line from the generated
activate script> bash`.

pi's Signet extension is installed once by hand with `signet connect pi`
(it writes `~/.pi/agent/extensions/signet-pi.js`, which Signet owns). The
host `signet` is exported from the personal container, so that command writes
the container release's extension. Run it again after each container upgrade.
On 2026-10-08 that brought in the fix for Signet-AI/signetai#2077: prompt-submit
no longer blocks input. The previous file is in
`~/.local/state/signet-pi-backup/`.

The tunnel also depends on AWS credentials from the LEGO credential process,
which gets them through the Azure CLI. On 2026-10-06 ECS replaced the Signet
task at 16:14 while that Azure call timed out, so the tunnel could not resolve
the new task and team Signet was unreachable for about 15 minutes. It recovered
without intervention once `az` answered again. If the tunnel log shows sessions
ending and none starting, run `AWS_PROFILE=bts-devrel aws sts
get-caller-identity` before anything else.

### mahakala model path: direct to the gateway

Since 2026-12-01 (`home-manager-gr04`), mahakala runs no Headroom. pi
(`lego-claude`), omp, Caveman Code, Claude Code and agent-shell send requests
to `https://api.genai.thelegogroup.com/anthropic`. That is `baseUrl` +
`paths.anthropic` in `gateway.json`, the same URL as `lego-claude-direct`.

The measurement for the decision, over 24 h on mahakala with Headroom 0.45.0:
- Headroom saved 43.5k of 78.9M input tokens (0.055%).
- It used about 1,470 CPU-s and about 1.1 GB of RAM and swap.
- It added p90 1.6 s and max 24 s of latency
  (headroomlabs-ai/headroom#5105).

Guix Home no longer declares the headroom container, and `container-updater`
no longer pulls its image. The `headroom-data` volume stays declared, so its
savings ledgers and models are kept. M-02877 is not changed.

The gateway refuses a request body with a `diagnostics` field:
`400 diagnostics: Extra inputs are not permitted`. Claude Code 2.1.332 sends
that field when `_CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL=1` is set. Headroom
removed the field, so the problem was not visible before. On 2026-12-01 we
removed that variable and the `127.0.0.1:18787` `ANTHROPIC_BASE_URL` from the
user-owned `~/.claude/settings.json` (backup `settings.json.bak-gr04`). Its
`env` has priority over the wrapper's `--set-default` values.

On the day of the change, a temporary pass-through
(`~/.local/state/headroom-bypass/shim.mjs`) listened on `127.0.0.1:18787`.
It forwarded sessions that started before the change to the gateway's
`/claude` endpoint. Stop it when no process uses port 18787.

Verify:
- `grep -h baseUrl ~/.pi/agent/models.json ~/.omp/agent/models.json
  ~/.cave/agent/models.json` shows the gateway, not `127.0.0.1`.
- `grep ANTHROPIC_BASE_URL "$(readlink -f "$(command -v claude)")"` shows the
  gateway.
- `herd status` does not list `headroom`.

To go back, revert the `home-manager-gr04` change, run
`just deploy-mahakala-hm-only` and `guix home reconfigure`.

### Token proxy chain (M-02877)

One launchd agent runs Headroom in an Apple `container` image on the
`proxy-chain` network, at `127.0.0.1:18787`. Headroom forwards to the LEGO
gateway's `/claude` endpoint. `com.headroom.watchdog` probes Headroom's
`/readyz` every minute and recovers a wedged container. Logs:
`/tmp/{headroom,headroom-watchdog}.{log,err}`.

We deleted local-model-proxy and Phoenix on 2026-10-14. local-model-proxy
forwarded each request byte for byte. It only counted tokens and sent traces
to Phoenix. The gateway records the same data with billed costs (see "Measure
the chain"). local-model-proxy kept Headroom's container IP from its own start,
so it returned 502 after each Headroom restart. The watchdog recycled it 30
times. If the two containers still run after the deploy, stop them with
`container stop local-model-proxy phoenix`.

The chain was down on 2026-10-06 for two independent reasons:
- Every start pulled `:latest` first and ran the container only if the pull
  succeeded. One pull hung for over 21 minutes while the image was already
  cached. Pulls are now bounded at 300 s, and a cached image starts when the
  pull fails or times out.
- The new Headroom image refuses to bind `0.0.0.0` without a proxy token, and
  it exited at start. A token collides with the gateway bearer that the
  harnesses already send. So every host publishes the port on loopback only
  and sets `HEADROOM_ALLOW_UNAUTHENTICATED_BIND` (`gateway.json` holds the
  reasoning). mahakala's Guix config reads the same value.

The watchdog matches its process with the exact container name
(`--uuid headroom`). A substring match killed a test container named
`headroom-test` on 2026-10-06.

Since 2026-11-01 pi uses the chain too, with Caveman's proxy in front. The
den-owned `lego-claude` provider (`modules/M-02877/token-toolchain.nix`) sends
each request to Caveman's `lego-claude` compat mount (`127.0.0.1:8787`). Caveman
forwards it to Headroom, and Headroom to the gateway's `/claude` endpoint. See
"pi through the chain" below.

From 2026-10-14 to 2026-11-01, pi went straight to the gateway's `/anthropic`
endpoint. That is the gateway's documented endpoint for pi, and it caches like
`/claude` in an A/B test. We measured the reason on 2026-10-14 from the
gateway's request log:
- Headroom 0.40.0 in `cache` mode loses its prefix lineage when the previous
  request ended in a one-shot message. Signet's pi extension adds such a
  message to the first request of each prompt.
- Headroom then forwards the original bytes of turns that it compressed
  before. The provider writes the conversation to the cache again.
- One session lost about 945k cache-write tokens in this way, and up to 274k
  tokens for one prompt (headroomlabs-ai/headroom#4213). Headroom saved 0.6%
  of input tokens in the same period.
- A controlled A/B test in pi RPC mode showed the same difference.

Headroom 0.41.0 fixed that (#4213). The A/B runs of 2026-10-23 and
2026-11-01 keep the cache through Headroom. Claude Code, omp and Caveman Code
use Headroom as their first hop (`modules/agent-providers.nix`). A running pi
session keeps the provider it started with, so a pi session from before the
deploy stays direct until it restarts. `/model lego-claude-direct/...` goes
straight to the gateway (see "pi through the chain").

#### Prompt cache

Cache writes are the largest cost. In the 7 days to 2026-10-14, the gateway's
`/usage` for all visible accounts shows these parts of the estimated cost:
cache writes 59%, cache reads 27%, output 13% and input 1%. An Opus 5.5 cache
read costs 5% of an input token. A cache write costs 25 times a read. So a
change that breaks the prompt cache costs more than any compression saves.

`gateway.json` gives pi's models a `cost` block and `promptCache.short = 300`.
With both, pi keeps the cache warm during a long tool run and shows the
session cost. `cacheWarming` stays at its default, `streaming`. We measured
this on 2026-10-14 with a 330 s tool call on Sonnet 5.5:
- With the two keys, pi sent one `cache_warm` request. The next request read
  49,779 tokens from the cache and wrote 132.
- Without them, the cache expired. The next request wrote 25,621 tokens.

`cacheWarming: "idle"` also warms the cache between prompts. We do not set it,
because pi does not document when it stops for an abandoned session.

#### Measure the chain

The gateway's app API at `https://app.genai.thelegogroup.com` records every
request with billed usage. It takes an Entra token, not the gateway key:
`az account get-access-token --scope api://917243ee-d114-44a7-bb10-09ae72bf100d/.default`.
- `GET /usage?start=…&end=…&interval=day&group_by=model` returns token and
  cost buckets, with cache reads and writes. `interval=5m` and
  `group_by=account` also work.
- `GET /logs?window=last_24h&account=<id>` lists sessions.
  `GET /logs/<session>` lists the turns and their usage.
- `GET /logs/<session>/requests/<request>` returns the stored request body.

The gateway starts a new session when a request does not extend the previous
one, so one pi session can show as several sessions. The stored `tools` list
of a request holds only the tools that the conversation called. pi's session
files record the usage and cost of each request.

#### Caveman

Caveman runs in Pi without its cloud features. The npm CLI owns the native
release selection; den owns the proxy service, routes, and extension shim.
On 2026-11-10, CLI 4.1.0 and the running `bin-v4.1.0` proxy were verified.
The six native files matched the installer's hashes. `/health/live` returned
200 with the expected instance identity, and the recovery-store check passed.

For an update:
1. Preserve the existing CLI, binaries, configuration, and private SQLite stores.
   Use SQLite's backup API for live databases. Check the copies before proceeding.
   A standalone backup can need `PRAGMA journal_mode=DELETE` on the copy before
   a read-only `PRAGMA quick_check`; do not change the live database's journal mode.
2. Install the selected CLI with `npm install -g @caveman-ai/cli@4.1.0`.
3. Run `caveman setup --install --json`. This installs only the native binaries.
   `--agents` cannot be combined with this form. Preserve the installer result.
4. Keep cloud routing and telemetry off. `caveman telemetry off` records that
   choice; den also sets `DO_NOT_TRACK=1` for the proxy and hook CLI.
   If module setup is needed, run `caveman setup --agents none` separately.
5. Coordinate a quiet window and hold the M-02877 switch lock. Use a control
   session whose model requests do not depend on the proxy being restarted.
   Request `SIGTERM` through the existing `com.dktaohan.caveman-proxy` launchd job.
   Its documented drain is five seconds, so a long request can require a retry.
6. Verify the new PID, native version, `compress` mode, `start` ownership, MCP
   recovery, and `/health/live`. Compare instance identities without printing them.
   Run `caveman-proxy recovery-store check`; a version string alone is insufficient.

An open pooled socket is not proof of an active model request. The first
2026-11-10 socket-count check prevented a restart; the supported drain worked.
The first readiness probe used an incorrect URL. Correcting it to `/health/live`
verified the already-running proxy without another restart.

The release now includes the prompt-cache fix from #1376. The old binary
replacement and npm-bundle patch are retired. Existing Pi sessions still need
a reload to use newly installed extension code.

Do not install `caveman-native.js` beside den's shim. Blocks is a separate,
optional component; a native-binary update does not resolve its Codex hook
issue or add a Pi harness.

The modules and pi, measured on 2026-10-15:
- `output`, `input`, `waste-fixes` and `browse` are on.
- `scripts` (Caveman Blocks) is on for Claude Code and Codex. Blocks has no pi
  harness yet (caveman-ai/blocks#11). Its Codex entry runs `--harness claude`,
  which we asked about in caveman-ai/blocks#12. The current upstream profile
  intentionally uses that grammar for Codex; its `codex` alias selects the
  same parser. The label alone does not establish a failure. Verify actual
  host events rather than changing it blindly. Blocks follows the Caveman
  telemetry decision in `cloud.json`, which is off since 2026-10-23.
- `routing` is off. Auto (`caveman-auto`) reaches only the Claude Code and
  OpenCode model pickers, not pi (JuliusBrussee/caveman#1286). It also needs a
  Caveman Cloud sign-in, and each routed request sends the latest prompt (up
  to 128 KiB), the prompt before it and the last reply to Caveman Cloud. That
  is a cloud feature, and we do not use cloud features.

Historical measurements, not a benchmark of the current release: one Pi
session on 2026-10-23 (pi 1.4.0,
Claude Haiku 4.5, the same 8 prompts per run, `~/.cache/chain-test/cave-max.sh`):

| Run | Cache-write tokens | Cost |
|---|---:|---:|
| No Caveman extension | 38,685 | $0.107 |
| Released extension, `bin-v4.0.2` runtime | 131,658 | $0.234 |
| Extension from #1376, `bin-v4.0.2` runtime | 35,975 | $0.112 |
| No extension, requests through a `bin-v4.0.2` compat mount | 40,089 | $0.112 |

Caveman behaviours that shape this design:
- Default Anthropic and OpenAI upstreams must name the approved gateway.
  Leaving a public default can disclose the gateway credential. Named compat
  mounts send normal model traffic through Headroom.
- pi sends the key as the bearer and as `x-api-key`. The gateway accepts only
  the bearer. A `bin-v4.0.2` compat mount with `wire_dialect: anthropic`
  forwards the bearer and compresses Anthropic requests. It compressed a JSON
  and log tool result from 29,956 to 867 tokens. It does not compress prose:
  pi's markdown tool outputs, already trimmed by RTK and context-mode, come
  through unchanged. Since 2026-11-01, `lego-claude` uses the `lego-claude`
  mount (see "pi through the chain").
- Pi must name the real upstream so the extension can prove the route.
  Changing only that URL is insufficient: the old empty `x-api-key` override
  also fails the header check. Removing both obsolete workarounds passed the
  router regression; the compat mount preserves matching bearer credentials.
- Release 4.1.0 includes the native-store fix for #1279. Keep runtime and
  recovery checks separate from the CLI version check. Outputs below 4096
  bytes remain unmasked, and a recovery query is explicitly an excerpt.
- Since 4.0.1, the extension does not shrink tool output in a session that
  cannot call `caveman_retrieve` (#1211). So the den-generated `techwriter`
  agent does not name `caveman_retrieve` in its `tools:`.

The shim (`~/.pi/agent/extensions/caveman.js`) only loads the npm-installed
extension (`dist/caveman-pi-extension.mjs`).

#### Independent reviewer

Reviewer-agent 1.4.8 is installed for Claude Code from the permanent checkout
`~/.local/share/reviewer-agent`. Its project backend is Pi. The 309 Claude
smoke tests, layering check, 55 Git-tool tests, and 8 real-Git tests passed.
This is separate from the existing GitHub `pr-reviewer` daemon.

The default Pi reviewer process inherited global compactors. In a real probe,
its 30,964-byte staged diff became a 187-byte recovery pointer, but the reviewer
could not call the recovery tool. It missed two of three sentinel values.
The isolated process read the complete diff and returned all three values.

Den supplies `~/.local/bin/reviewer-pi` for that role. It loads only the
read-only Git extension and the mandatory Decapod prompt gate. Its final tool
allowlist excludes Bash, edit, and write, even if the caller supplies a broader
list. Main Pi sessions keep their normal extensions. After deploying the launcher, set reviewer-agent's
relocation-aware `config_file()` `piBin` field to that absolute path and verify
that the hooks resolve it. Preserve all other reviewer configuration.

Both review switches remain off, and no risk receipt was created. A fresh
Claude Code session must load the plugin before the operator confirms settings
and performs any exact risk-acceptance invocation. The first real reviewed
commit is the end-to-end gate check; installation tests are not that proof.

The Codex adapter is not installed. Its 1.4.8 suite fails
`test_reviewer_launch_environment_remains_stable`: Git inherits a nonexistent
`TMPDIR` and cannot create a commit when SSH signing is enabled. Do not disable
signing or skip the test to make this adapter appear ready.

#### Headroom 0.41.0 fixes

Headroom 0.41.0 (released 2026-10-14) introduced the fixes
for the two bugs that `gateway.json` worked around with 0.40.0. So the
container runs without `HEADROOM_NO_MEMORY_TOOLS` and `HEADROOM_EXCLUDE_TOOLS`
(den#41):
- headroomlabs-ai/headroom#4009, fix #4013. When the model calls a Headroom
  memory tool and a client tool in the same turn, Headroom gives the turn back
  to the client. It no longer sends a continuation that the provider rejects
  with a 400. Headroom injects its `memory_save` and `memory_search` tools
  again.
- #4010, fix #4014. `caveman_retrieve` is in Headroom's built-in
  `DEFAULT_EXCLUDE_TOOLS` and `DEFAULT_VERBATIM_EXCLUDE_TOOLS`. Its output
  passes through byte for byte. The old `HEADROOM_EXCLUDE_TOOLS` entry only
  stopped the lossy step, so indented JSON still arrived minified.

We checked both on 2026-10-23 in the running 0.41.0 image: the two sets in
`headroom.config`, and the guard in `headroom/proxy/handlers/anthropic.py`.
Kompress still deletes keywords from a fenced code block inside a mixed tool
result (headroomlabs-ai/headroom#4214). It still does so in 0.44.0. On
2026-11-12 the real model on the 0.44.0 router cut the #4214 fence from 1,324
to 1,144 characters, and the result no longer parsed. That happened both with
and without code-aware routing. With `enable_kompress=False` the fence stayed
intact. The launch command therefore sets `HEADROOM_DISABLE_KOMPRESS=1`,
which the proxy maps to `enable_kompress=False` for the Anthropic and OpenAI
routers. It logs `Kompress: DISABLED` at start. JSON, log, diff and code
compression still run. Remove the variable when a release contains
headroomlabs-ai/headroom#4787. The team guide (LEGO/agentic-engineering-community#148)
gives the same setting. A change to Headroom's settings
restarts the Headroom container, which is in the model path of the other
harnesses. Apply it from a plain terminal.

When you test by hand, use container names that do not start with `headroom`,
and spare loopback ports (28787 and 28788 were used). Verify Headroom with
`curl -s 127.0.0.1:18787/readyz`. Then send a `/v1/messages` call with the
gateway key as `Authorization: Bearer`. The gateway rejects the key when it
arrives only as `x-api-key`.

#### Headroom state and CodeGraph in pi

The Headroom container keeps all of its state on the `headroom-data` volume:
`HEADROOM_WORKSPACE_DIR=/data` and `HEADROOM_MEMORY_DB_PATH=/data/memory.db`.
Before 2026-10-23 only `proxy_savings.json` was on the volume. The memory,
`--learn`, the CCR store and the `headroom savings` ledger reset at each
restart (den#62, headroomlabs-ai/headroom#4443). `HEADROOM_STORE_URL` is gone,
because the proxy never read it.

Since 2026-11-01 the HuggingFace model cache is on the volume too:
`HF_HOME=/data/huggingface` and `HF_HUB_DISABLE_XET=1`. Headroom downloads its
models (Kompress int8 ONNX 261 MB, MiniLM ONNX 86 MB) before it listens. With
the cache in the container layer, every restart downloaded them again. On
2026-11-01 the Mac's Wi-Fi gave 0.1 MB/s, and the xet transfer stayed at
0 bytes. So each new container was still downloading when the watchdog
recycled it, every 10 minutes, and pi, Claude Code and omp had no Headroom for
hours. On the volume the models download once, and an interrupted download
resumes over plain HTTPS.

Until 2026-12-01, mahakala's Guix Home config set the same variables
(`guix/home-configuration.scm`): `HEADROOM_WORKSPACE_DIR`,
`HEADROOM_MEMORY_DB_PATH`, `HF_HOME` and `HF_HUB_DISABLE_XET`. Until 2026-11-01 it still read the
`storeUrl` and `savingsPath` keys, which left `gateway.json` on 2026-10-23, so
`guix home reconfigure` failed on the missing key, and mahakala ran its Guix
Home generation of 2026-09-25. In that generation, shepherd started headroom
at login before the network was up. Every `podman run --pull always` exited
125, and shepherd disabled the service for 45 hours. The config now uses
`--pull newer`, which runs the local image when the registry cannot be reached.

To keep the watchdog from recycling a Headroom that is still downloading, write
a future time into its cooldown file:
`echo $(( $(date +%s) + 7200 )) > /tmp/headroom-watchdog.cooldown`. The
watchdog acts again 10 minutes after that time.

pi offers CodeGraph's one tool, `codegraph_explore`, to the model directly
(`exposure = "direct"`). With the default `codemode` exposure, the model made
0 calls in 60 sessions (den#63).

#### Headroom storage admission

The pre-rollout check found ext4 metadata errors on the live `headroom-data`
volume, including an unreadable, unopened temporary file from the atomic
savings writer. The canonical savings JSON is valid and all 1,587 SQLite files
passed read-only `quick_check`; that does not make the filesystem healthy.
Preserve the original volume and use the clean `headroom-workspace` volume as
the configured target. The launch script rejects an unavailable or malformed
volume inventory and refuses to replace a legacy instance until that target
exists. It also checks image availability before stopping the old container.
The target's existence is not proof of a complete restore. Restore and verify
into `headroom-workspace` first; quiesce Headroom writers, refresh the final
copy, and only then switch. Use `lego-claude-direct` or a control terminal that
does not depend on Headroom during this work. A new host with no legacy volume
keeps normal initialization.

A blocked guard logs its reason to `/tmp/headroom.err`; launchd KeepAlive retries
it. If it blocks after a switch, finish the verified restore or roll back to the
previous generation, which still mounts `headroom-data`. That restores the old
availability path, not filesystem health; retain the damaged volume and backup.

A private restore rehearsal verified 1,641 workspace files, started Headroom
0.44.0 on a fresh native volume, and compared 1,586 non-empty SQLite databases
across 6,866 ordinary tables without a removed or changed existing row. The
empty legacy database file was also preserved. Temporary resources were removed.
The online backup is a recovery point, not a global snapshot of later writes;
quiesce writers and refresh mutable state at cutover. Keep the original volume
and private backup afterward. Do not run filesystem repair on a mounted volume.
Offline repair is a separate owner decision after the backup.

#### Dagger engine version and rollback

`Justfile` pins the Dagger engine to v1.0.0 by digest. A new CLI does not
upgrade `den-dagger-engine`, and `just dagger-check` deliberately preserves an
existing container. Query the running engine separately with `dagger query
--no-load-module` and a `{ version }` request before claiming a version update.

Use the shared switch lock for the live replacement. Check for active clients,
stop the engine cleanly, and export the `dagger-engine-den` volume through
Podman before changing its image. Keep the old container under a rollback
name and retain the volume archive privately: engine caches can contain source
code. Verify the new engine and a synthetic workload before dropping rollback
material. If the new engine changes persisted state and must be reverted, stop
it and restore the volume as well as the old container. An old image alone is
not a complete data rollback. For source rollback, restore both the module's
`engineVersion` to `v1.0.0-beta.27` and `dagger_engine_image` to
`registry.dagger.io/engine:v1.0.0-beta.27@sha256:ad121f720ed9bfb8e740f99dd783fa8472965a5e262fc64ff3ef2634cea1e6dd`.

#### pi through the chain

An isolated 2026-11-10 probe used Caveman 4.1.0 and Headroom 0.44.0 with real
Haiku Messages and GPT-6 Luna Responses requests. All six requests succeeded
and preserved three synthetic sentinel values. The final Claude request read
13,180 cached input tokens without a cache write; OpenAI read 11,625 cached
tokens and wrote 14. Temporary services were removed. This proves the tested
protocol, authentication, fidelity sample, and cache boundaries, not a net
cost saving or a completed live rollout.

context-mode replaces a large tool result with a short selection and a
`ctx_search` pointer. Up to 2.1.7 it also did this to a Caveman recovery
result, so the model got another pointer instead of the recovered text.
context-mode 2.1.8 added `contextMode.excludeTools` (context-mode#1367): a
listed tool's result stays whole. den declares `caveman_retrieve`,
`headroom_retrieve` and `mcp__caveman__retrieve` through
`piAgent.settings` in `modules/M-02877/token-toolchain.nix`. context-mode
reads the list through `pi.getSettings()`, so a running session needs
`/reload`. Check: run a 6,828-byte synthetic result through the installed
extension's `tool_result` handler. A listed tool returns it exactly, and
an unlisted tool (`search_retrieve`) still gets the pointer. The local
patched build from 2026-11-11 is no longer configured.

The configured Pi routes are defined by `agentProviders.pi` and its optional
`openai` route in `modules/M-02877/token-toolchain.nix`:
- Pi names Headroom directly: its root for Claude, and `/v1` for OpenAI.
- Caveman selects `/w/pi/compat/lego-claude` or
  `/w/pi/compat/lego-openai/v1` only after route and recovery checks pass.
- Both mounts forward the bearer and `x-headroom-cwd`. The Claude mount uses
  `wire_dialect: anthropic`; the OpenAI mount preserves Responses API shape.
- `CAVE_SSRF_ALLOWLIST=127.0.0.1` permits only the required loopback upstream.
  Caveman 4.1 reports a refused upstream as `cave_upstream_blocked`.
- The launchd job owns `127.0.0.1:8787`. If that listener is absent, for
  example while a switch restarts it, a Pi hook can start its own proxy
  (`owner: wrap` in `~/.caveman/run/8787.json`). That proxy keeps the port.
  On 2026-11-11 such a proxy started without the allowlist, so new Pi
  sessions received 502 `cave_upstream_blocked` while the job looped on
  "address already in use". Two measures now prevent this. The pi shim
  exports the same allowlist to hook children. `caveman-proxy-serve` stops a
  `wrap` proxy before starting, but only when the run file names it and that
  PID's executable is `~/.caveman/bin/caveman-proxy`. An in-flight request
  on the replaced proxy can fail once. Check: `jq .owner ~/.caveman/run/8787.json`
  should print `start`.
- Headroom receives explicit Anthropic and OpenAI gateway targets. The OpenAI
  API root in `gateway.json` excludes `/v1`, which Headroom appends itself.

A provider URL that already names Caveman defeats the extension's route proof.
An empty `x-api-key` override also fails. Neither workaround belongs in the
managed proxy route. When routing is not established, Pi uses its configured
Headroom upstream; transparent failover of an in-flight request is not promised.

Keep a control path outside any proxy being restarted. A plain terminal is one
option. `lego-claude-direct` and `lego-openai-direct` preserve the selected
model catalog and authentication while reaching the approved gateway directly.
Provider activation keeps the user's saved default and unrelated providers.

| To change | Direct | Through the proxies |
|---|---|---|
| The current session | `/model lego-claude-direct/<model id>` | `/model lego-claude/<model id>` |
| Every new session | the same pick, then Ctrl+S in the `/model` picker | the same pick, then Ctrl+S |
| One launch | `pi --provider lego-claude-direct` | `pi --provider lego-claude` |

Ctrl+S saves the pick as pi's default (`defaultProvider` and `defaultModel` in
`~/.pi/agent/settings.json`), and den keeps a saved default. Use the direct
provider while a hop is down; the old hand-made `anthropic-proxy` provider has
no `promptCache`, so pi does not keep its cache warm.

What we measured on 2026-11-01 with `~/.cache/chain-test/chain-ab.sh`: an
isolated pi agent dir with a one-shot stand-in for Signet, a private bin-v4.0.2
Caveman proxy on `:18797`, and a test Headroom 0.42.0 container on `:28787`.
pi 1.4.0, and every tool at its latest release:

| Session | Direct | Headroom | Caveman | Caveman, then Headroom |
|---|---:|---:|---:|---:|
| Haiku 4.5, 8 prompts, mean of 4 runs | $0.121 | $0.116 | $0.108 | $0.131 |
| Haiku 4.5, 16 prompts with long reads, 1 run | $0.420 | $0.417 | $0.387 | $0.371 |
| Opus 5.5, 16 prompts with long reads, 1 run | $1.657 | not run | not run | $1.693 |

- The cache holds through both hops. No request re-wrote the conversation,
  and the cache writes of a session track its number of requests.
- Opus 5.5 with thinking runs through both hops without an error.
- The run-to-run noise is large: the same 8 prompts took from 14 to 29
  requests. The chain's cost is within that noise of direct.
- Caveman's compat mount removed 0 tokens in these sessions. It compresses
  JSON and logs, not prose. Headroom removed about 200k tokens over 224
  requests, mostly from content that the cache already held.

#### The chain switch

`modules/pi.nix` seeds `~/.pi/agent/chain.json` once and applies it, and
`pi-chain` edits that same file at runtime through the same shell code, so an
activation and `pi-chain enable <layer>` cannot disagree. The seed is rtk and
billion-context on, context-mode, caveman and headroom off.

Extension layers switch by file placement, not by a settings entry. pi
auto-discovers every file in `~/.pi/agent/extensions`, and an `extensions`
entry is additive, so removing one does not stop pi from loading the file.
`pi-chain disable rtk` therefore moves `rtk.ts` to
`~/.pi/agent/extensions-off/`, and `enable` moves it back. `pi-chain status`
prints a note whenever `chain.json` and the installed files disagree, which a
`caveman enable pi` can cause.

Package layers change `settings.json` `packages` only: pi installs what it
lists, so the script writes the entry and never runs npm itself.

A provider is only usable with a model it serves, so the chain sets
`defaultProvider` and `defaultModel` as one pair: OpenCode Go with
`deepseek-v4.1-flash`, or `lego-claude` with `claude-sonnet-5-5` when Headroom
is on. OpenCode Go does not include `claude-sonnet-5-5`; a pair that mixes them
fails on its first request with `Model ... isn't included in OpenCode Go`.
That is why the activation runs after `piPackages` — `pi install` rewrites the
same file.
#### billion-context (evaluated 2026-11-01, not installed)

billion-context (ranxianglei/billion-context, MIT) lets the model fold old
turns into summaries, through its own pi extension and loopback proxy. We
tested 0.1.210, 0.1.211 and the build of its PR #4898, and did not install it:
- On Opus 5.5 with thinking, one session failed after its third fold. Every
  later request got 400 "`thinking` or `redacted_thinking` blocks in the latest
  assistant message cannot be modified" (billion-context#4885). The fix, PR
  #4898, is not in a release. Two later fold sessions, on 0.1.211 and on the PR
  build, finished.
- Its tools join the request only from the second request of a session, so
  each session, and each subagent run, re-writes about 20k cache tokens once
  (billion-context#5459).
- Cost against direct: +31% (Haiku 4.5, 8 prompts, 4 runs), +13% (Haiku 4.5,
  16 prompts with long reads, 2 runs) and +25% (Opus 5.5, through the chain,
  no fold). In one Haiku run, the model answered 2 recall questions wrongly
  after a fold.
- Its subagent tools (`acp_delegate`) overlap chorus-pi's `subagent`.
  `"pi": {"subagents": false}` in `~/.config/billion-context/billion-context.json`
  turns them off.

Run `chain-ab.sh direct bili bilicavehr` again when a release includes #4898.
Declare it unpinned (`npm:billion-context`), like the other pi packages. Its
proxy then also updates it through pi between switches.

### Server auto-upgrade and human SSH keys (paphos, oracle)

paphos (daily `05:00` local, up to 20 minutes late, reboots `05:00`-`06:30`) and oracle (daily
`04:00` UTC, reboots `04:00`-`05:00`) run `nixos-upgrade.service` against the
published flake `github:worldofgeese/den`, not a local checkout. They build
whatever is on `main`, with one exception: nixpkgs. Each run passes
`--override-input nixpkgs github:NixOS/nixpkgs/nixos-unstable`, so a security
fix lands within a day of reaching nixos-unstable. Before, it waited for
someone to commit a flake.lock. In October 2026 the committed lock held both
servers on mid-October nixpkgs through the Black October fixes:

- Node 22.23.4, which carries Pangolin's Node2Shell fix on oracle.
- cacert 3.131.1, which removes the eMudhra root.
- Forgejo's security releases.

Every other input stays pinned by the committed lock. nixos-unstable advances
only after Hydra's NixOS tests pass. A run that fails to build leaves the
running system in place. paphos' hourly health check sends these Telegram
alerts:

| Alert | Sent when |
|---|---|
| `nixos-upgrade-failed` | The upgrade unit is in the failed state. |
| `reboot-pending-<n>d` | An installed kernel has not been booted for two days. |
| `nixpkgs-stale-<n>d` | The running system's nixpkgs (`BUILD_ID` in `/etc/os-release`) is 14 days old. |

The last two catch upgrades that stop landing without a failed unit. That is
how paphos ran kernel 7.0.3 for 175 days with 7.3 installed.

paphos also acts as an off-box LAN watchdog for Marble (`modules/paphos/ops.nix`,
`home-manager-832c.15.6`): `users.users.fleet-heartbeat` authorizes
`marble@loving-kypris` (from `modules/paphos/_keys.nix`) with a restricted
command that atomically writes the current Unix epoch to
`/var/lib/fleet-heartbeat/marble`. On the hourly health check timer (45–115 min
effective detection latency once the first heartbeat lands — confirm the first
heartbeat after deploy), paphos alerts on Telegram if `marble` is stale for >45
minutes (`marble-heartbeat-stale-<n>m`) or if the local Forgejo bare repo
`/var/lib/forgejo/repositories/kypris/openclaw-config.git` lacks `refs/heads/main`
(`marble-standby-repo-unhealthy`).

Unattended reboot on paphos: the LUKS root unlocks through Tang, which is
network-bound disk encryption. `boot.initrd.clevis` holds the passphrase
sealed to the Tang server on mother (`192.168.99.200:7500`). That server is a
root-owned container built from Fedora's `tang` package by
`/volume1/@local-sbin/tang/rebuild.sh`, and a weekly root cron job rebuilds
it. Its keys are in `/volume1/@tang-db`.

If paphos is off the home LAN, or mother does not answer, the initrd waits
for the passphrase over SSH as before: `ssh -p 2222 root@paphos`.

The sealed passphrase exists only on paphos, at
`/etc/secrets/initrd/root.jwe`, and in its initrd. It is never in this
repository. Create it once, and again after a Tang re-key or a passphrase
change, with `sudo /etc/secrets/initrd/enroll-tang.sh` on paphos. The script
verifies that the Tang round trip unlocks the disk before it keeps the file.
Without `root.jwe` the upgrade build fails and alerts as
`nixos-upgrade-failed`.

The reboot window opens after mother's Monday `04:00` DSM auto-update, so
Tang is up when paphos boots. The run starts inside the window because NixOS
checks the window when the build finishes. Outside it, the run skips the
reboot and, when the kernel changed, the switch too. Until 2026-10-30 paphos
started at `03:30`, so it skipped every reboot.

Firmware: paphos runs fwupd. `paphos-firmware-update` (daily `04:30`) applies
what LVFS offers, such as UEFI dbx updates. A capsule installs on the next
boot, so `paphos-firmware-reboot` (daily `06:00`, inside the window) reboots
when an update is pending (fwupd `UpdateState` 1 or 4), unless
`nixos-upgrade.service` is still running. mahakala applies LVFS firmware every
six hours through an mcron job in `guix/system.scm`; a laptop is often asleep
at night, and its capsules install at the next reboot. loving-kypris is not
managed by den: it runs the same fwupd check daily at `04:00` from local units,
and bootc (`bootc-fetch-apply-updates.timer`, daily `04:30`) applies its uCore
image updates.

Invariant: evaluating a server configuration MUST NOT depend on mutable remote
content. A hash-pinned fetch of a URL whose content can change (for example
`https://github.com/worldofgeese.keys`) passes on any machine that still has
the old download cached. It then fails on a host as soon as that host's store
is garbage-collected. That makes the breakage silent locally and in CI.

Human SSH keys for `kypris@paphos` and `nixos@oracle` therefore come from
`modules/_worldofgeese.keys`, a vendored, byte-exact copy of the GitHub keys
endpoint. `modules/_github-ssh-keys.nix` returns that path. After adding or
removing a key on GitHub, refresh it with
`curl -fsSL https://github.com/worldofgeese.keys -o modules/_worldofgeese.keys`.
Review the diff and merge. The next upgrade applies it. To apply it now, run
`sudo systemctl start nixos-upgrade.service` on the host. If you forget the
refresh, the new key is not authorized yet. Upgrades keep working.

Marble's key (bead home-manager-832c.12.24, openclaw-config ADR-0007) is
the one non-human key with the owner's reach on paphos. `modules/paphos/_keys.nix`
holds it as `marble`, and `modules/paphos/system.nix` adds it to kypris'
`authorized_keys` with `from="192.168.99.134,100.80.28.13"` (loving-kypris'
LAN and tailnet addresses) and `command=` a login shim. The shim does not
filter. It writes one journal line per request under tag `marble`
(`journalctl -t marble`) and then runs the command unchanged, interactive
logins included. The `from=` pair only stops a stolen copy of the key from
working elsewhere. paphos ran this change from its workspace branch before it
merged (generation 120, 2026-12-01). Until it is on `main`, the daily
auto-upgrade rebuilds from `main` and drops the key. Check from marble with
`ssh paphos id -un`, which prints `kypris`.

Incident 2026-10-07: both hosts' upgrades failed with `hash mismatch in file
downloaded from 'https://github.com/worldofgeese.keys'` after the
`google-pixel-fold` key was added on GitHub (2026-09-30). This was the second
occurrence. The first was fixed on 2026-09-09 by bumping the pin. Vendoring
the file removed the failure mode.

oracle `/boot` invariant: `/boot` is the OCI image's 249 MB ESP. Because it
is a separate partition, GRUB copies the kernel and initrd of every menu
generation into it (about 89 MB per aarch64 generation). install-grub copies
the new files before it deletes obsolete ones. So `/boot` must never hold
more than one generation's files after an install, which means
`boot.loader.grub.configurationLimit = 1`. The peak during an upgrade is then
two kernels (about 180 MB). The tradeoff: GRUB offers no older generation. To
keep fallback entries, mount the ESP at `/boot/efi` instead so that GRUB
reads kernels from the store. That migration needs a supervised reboot.

Incident, oracle part: oracle's last successful upgrade was 2026-09-24. From
2026-09-25 the copy of kernel 6.18.53 failed with "No space left on device".
Each failed attempt left a partial `*.tmp` copy in `/boot/kernels`, and nothing
cleans those up, so every later upgrade failed too. From 2026-10-02 the keys
hash mismatch masked this. Nothing alerted on oracle's failures for 13 days.
At the time, only paphos' own `nixos-upgrade.service` was monitored, by the
paphos health check, which pinged oracle only for relay reachability.

Monitoring: both servers' upgrade failures now alert through the same
Telegram bot. paphos' hourly `paphos-health-check` sends
`nixos-upgrade-failed`. paphos' hourly `paphos-oracle-relay-check` logs in
as `upgrade-status@oracle`, which can only run the forced command
`systemctl is-failed nixos-upgrade.service`, and sends
`oracle-nixos-upgrade-failed`. If the probe gets any unexpected answer
(unreachable, auth failure, or a changed host key) it sends
`oracle-nixos-upgrade-status-unavailable`, so the probe cannot silently go
blind. The check identifies itself with paphos' host key, and oracle's host
key is pinned in paphos' `known_hosts`. Both keys are defined once in
`modules/_host-keys.nix`. If either host is reinstalled, update that file and
rekey the agenix secrets for paphos. The same file pins mother's host key for
`paphos-forgejo-backup`. If mother's SSH host key changes, the backup fails
with "Host key verification failed" until its pin changes.

The backup copies `/var/lib/forgejo` while Forgejo runs
(`backupScript` in `modules/paphos/ops.nix`). Forgejo rewrites its queue
store (`data/queues`, a LevelDB), `data/tmp` and `log` constantly, so tar
leaves them out: Forgejo rebuilds them on start, and the database dump
(`forgejo.sql`) holds the queued work that matters. Other files may still
change during the copy, such as the bleve indexers. tar then exits 1 ("file
changed as we read it"). The script logs that and goes on, because the
archive is complete apart from that file. Exit 2 or more still fails the
unit. Before 2026-12-20, exit 1 failed the backup, and that night no copy
reached mother until Marble ran it again.

### Forgejo to GitHub mirroring (paphos)

`services.forgesync.jobs.github` in `modules/paphos/forgejo.nix` runs
forgesync once a day (`OnCalendar = "daily"`). Each run gives every public,
non-fork, non-archived repository on paphos' Forgejo a push mirror to the
same name under `worldofgeese` on GitHub. `remirror = true` deletes and
recreates the push mirror on every run. A repository therefore stays private
to paphos only through the `exclude` list. Each entry is a Python regular
expression matched with `fullmatch` against the bare repository name. The
list itself lives only in `modules/paphos/forgejo.nix`. Read it there.

An exclude entry stops forgesync from creating new mirrors. It does not
remove a push mirror that already exists, and it does not delete the GitHub
repository. When you add an entry for a repository that was already mirrored,
delete its push mirror by hand through
`DELETE /api/v1/repos/kypris/<repo>/push_mirrors/<remote_name>`, and do it
after the deploy. Until paphos runs the new list, the next daily forgesync run
recreates the mirror. The GitHub copy keeps its content and history public
until it is archived or deleted. For `mythras-chargen` that decision is tracked
in `home-manager-r5r5`.

Deploy an exclude change the way you deploy any paphos change: merge it to
`main`, then start `nixos-upgrade.service` on paphos (or wait for the 05:00
run). Do not rebuild from `/etc/nixos`. That checkout is still pinned at
`4adf67a` with a May 2026 lock. On 2026-12-03 a `nixos-rebuild switch --flake
/etc/nixos#paphos` downgraded Forgejo from 17.0.2 to 16.0.3. The database
already carried the v17a migrations, so `forgejo migrate` refused to start
and Forgejo stayed down until generation 122 was switched back.

### mahakala desktop: Hyprland and the GPU driver (M-02877)

On mahakala (Guix System), Hyprland and Mesa both come from the Nix Home
Manager profile. At boot, the root shepherd one-shot `nix-opengl-driver` in
`guix/system.scm` points `/run/opengl-driver` at the `non-nixos-gpu` env of
the current HM generation (`targets.genericLinux.gpu` in
`modules/worldofgeese.nix`). Hyprland loads Mesa's `libgallium` into its own
process, using its own glibc. Mesa must therefore need a glibc no newer than
the one Hyprland was built against.

If those glibcs differ, Hyprland exits with
`MESA-LOADER: ... version GLIBC_2.4x not found` and `CBackend::create() failed`
in `~/.local/state/omarchy-session.log`, and GDM reports that as
"authentication error". This happened on 2026-11-01. HM generation 362 paired
a Hyprland built against glibc 2.42 with Mesa 26.2.5 built against glibc 2.44.
The failure only appeared after the next reboot, because only the boot service
re-points the driver link.

- **Check**: `$G/ld-linux-x86-64.so.2 --preload "$G/libc.so.6 $G/libm.so.6"
  --list <gpu-env>/lib/libgallium-*.so`, where `$G` is Hyprland's glibc
  `lib`. The output must contain no `not found` lines.
- **Hotfix** (lost on reboot): `sudo ln -sfT <older non-nixos-gpu>
  /run/opengl-driver`. Add a GC root for that env.
- **Fix**: deploy an HM generation whose Hyprland and Mesa share a glibc
  version, then reboot or re-point `/run/opengl-driver`.

`modules/omarchy.nix` replaces Omarchy's systemd-only calls in
`omarchy-system` (`uwsm stop`, `systemctl reboot`/`poweroff`,
`systemd-inhibit`, `systemd-run --user`) with
`hyprctl dispatch 'hl.dsp.exit()'`, elogind
`loginctl`/`elogind-inhibit`, and `setsid --fork`. The build fails if any
uncommented systemd call remains. Omarchy 4.5.0-rc2 merged the old
`omarchy-system-{logout,reboot,shutdown}` scripts into `omarchy-system`.
nixarchy replaces `enable-user-units.sh` with a no-op. The guard patches that
script only while it still calls `systemctl`.

The same override rewrites every `uwsm-app -- CMD` caller to
`omarchy-guix-app -- CMD`, a shim that runs the command without a systemd
scope. Omarchy 4.6 callers that pass scope properties
(`uwsm-app -p OOMPolicy=continue -- CMD`) lose the properties first. The build
fails if any uncommented `uwsm-app` call remains, apart from
`omarchy-agent-resume`'s probe for the `uwsm-app-daemon-*` FIFOs, which never
exist under Guix.

Hyprland's Lua configuration does not accept `hyprctl dispatch exit`.
It interprets that argument as `hl.dispatch(exit)`, but the global `exit`
does not exist. The launcher then reports `Logout failed`. Use the Lua
dispatcher constructor `hl.dsp.exit()` through `hyprctl dispatch`.

### mahakala desktop: the EWM session

GDM's EWM entry comes from the `ewm-desktop-session` package in
`guix/system.scm`. Its `ewm-session` script only runs the Home Manager
`ewm-start` launcher from `modules/workstation.nix`. That launcher unsets
`EMACSLOADPATH` and `EMACSNATIVELOADPATH`, then starts the Nix `emacs-pgtk`
with the `ewm` and `ewm-core` store paths on its load path.

Until 2026-11-02 the Guix script started the Guix Emacs (glibc 2.41) and
loaded the Nix `ewm-core.so` (glibc 2.44). The module load failed with
`version GLIBC_2.44 not found`, Emacs exited, and GDM reported
"authentication error". GDM remembers the last session, so the error remained
after the Omarchy fix until the user picked Omarchy again. Guix also exports
`EMACSLOADPATH` without a trailing colon. A Nix Emacs that inherits it cannot
find its own lisp (`Cannot open load file ... cl-lib`), so the launcher must
unset it.

- **Check**: run the `emacs` from `ewm-start` with `--batch`, its `-L` flags
  and `-l ewm`, with `EMACSLOADPATH` unset. `(featurep 'ewm-core)` must be
  `t`.
- **Deploy**: the change needs both the HM deploy (for `ewm-start`) and
  `just deploy-mahakala-system` (for the new `ewm-session`). Until HM is
  deployed, `ewm-session` prints an error and exits.

### mahakala desktop: Omarchy on elogind

`modules/omarchy.nix` keeps nixarchy's Quickshell patches and changes its
polkit dependency to use elogind. The default systemd library cannot find
the Guix desktop session. The agent then reports `No session for pid`.
The polkit client uses `/run/privileged/bin/polkit-agent-helper-1`, which
Guix supplies, instead of the NixOS path `/run/wrappers/bin`.

The keyboard indicator requires PyGObject and GLib typelibs. Its QML process
uses a Nix wrapper that supplies both dependencies. A plain Python
interpreter cannot import `gi`. Guix also has no `/usr/bin/python3`.
The Suspend and Hibernate menu actions use Guix's `loginctl`, not `systemctl`.

The brightness keys need write access to
`/sys/class/backlight/<device>/brightness`, which the kernel creates root-only
`0644`. eudev tags backlight devices `TAG+="seat"` for elogind's
`Session.SetBrightness` and grants nothing else, while Omarchy's
`omarchy-brightness-display` runs `brightnessctl`, which writes the sysfs file
directly instead of going through elogind and discards its stderr. A denied
write therefore left the OSD repainting the unchanged percentage.
`guix/system.scm` installs `90-backlight-video-write.rules`, which runs
`chgrp video` and `chmod g+w` on each backlight device for `add|change`, so a
driver reload or `udevadm trigger` restores the mode. Verified on 2026-12-02:
after `udevadm control --reload-rules` and
`udevadm trigger --subsystem-match=backlight --action=change` the file is
`root video 664`, `omarchy brightness display +5%` moves `intel_backlight`
from 40000 to 45600 (33% to 38%), and `10%-` moves it back.

The bar settings remain writable in `~/.config/omarchy/shell.json`.
On 2026-11-02, this file used an opaque background and `alwaysShow` for
`omarchy.indicators`. The clock used identical `format` and `formatAlt`
values to prevent a width change on hover. These settings survived the
Home Manager generation 364 and 365 deployments. A cropped screenshot
confirmed the opaque bar after the shell restart. The clock formats match;
the pointer-hover behavior still needs user verification.

Do not restart Quickshell while its session lock is active.
Deploy the profile first. Unlock the desktop before a shell restart.
With generation 365 active, the live shell logged `omarchy polkit agent
registered`. Its keyboard indicator process stayed active. The
`learn.keybindings` menu route displayed the populated Keybindings dialog
after the shell restart. The original failure did not recur.

The bar's menu button shows the Guix logo (`guixMenuIcon`: `logo/Guix.svg` from
the Guix artwork commit that Guix's `guix-icons` uses, rasterized to PNG
because this Quickshell build has no SVG image plugin) instead of nixarchy's
NixOS snowflake.

The PowerProfilesDaemon service remains absent. Its warning does not prevent
the bar or Keybindings dialog from starting.

Launcher actions that assume Arch or systemd are replaced at build time by
scripts in `scripts/omarchy-guix/`, installed over `share/omarchy/bin`:

- Install and Remove (`omarchy-pkg-add`, `-pkg-install`, `-pkg-aur-install`,
  `-pkg-remove`, `-pkg-drop`) map Arch names through nixarchy's
  `nixarchy-arch-packages.tsv` and app table to nixpkgs attributes. They edit
  `modules/omarchy-apps.json` in the den checkout (`DEN_DIR`, default
  `~/.config/home-manager`) and run `just deploy-mahakala-hm-only`, restoring
  the list if the deploy fails. NixOS options and PHP extensions are refused.
  `pkg-drop` only removes entries from that list and fails for anything
  declared elsewhere, which stops the `omarchy-remove-*` scripts safely.
- `omarchy-update` fast-forwards den and runs the three mahakala deploys.
- `omarchy-channel-set`, `omarchy-refresh-plymouth`, and `omarchy-dns` explain
  what governs that setting here (the nixarchy input, no Plymouth, Tailscale
  MagicDNS) instead of acting.
- The timezone menu lists `tzdata`'s `zone.tab` and edits `(timezone ...)` in
  `guix/system.scm`, then deploys the system. New logins pick it up.
- Reminders use detached `setsid` sleepers with state in
  `$XDG_RUNTIME_DIR/omarchy-reminders` instead of `systemd-run` timers.
- Crash capture (systemd-coredump) reports that it is unavailable; XCompose
  restarts fcitx5 when present.

The build fails if `systemctl`, `systemd-run`, `timedatectl`, `pacman`, `yay`,
or `nixos-rebuild` remains in a patched script. On 2026-11-02 the reminder
lifecycle (set, `show --json`, clear, sleeper killed), the timezone list, DNS,
channel, Plymouth, and the `pkg-add` refusals were exercised on mahakala.
The EWM module load check passed, but a full GDM login remains unverified.

### mahakala desktop: the LocalSearch file indexer is not installed

GNOME LocalSearch (Tracker3) does not index files on mahakala.
The Guix system profile does not contain the `localsearch` package.
In `guix/system.scm`, the `gnome-desktop-configuration` sets `extra-packages`
to the default `gnome-desktop-configuration-extra-packages` without
`localsearch`. That package was the only source of the D-Bus service files
`org.freedesktop.LocalSearch3*.service` and
`org.freedesktop.Tracker3.Miner.Files*.service`. Thus D-Bus cannot start
`localsearch-3`. The `tinysparql` library stays in the closure, because
GTK 4, gnome-shell, Nautilus, and other packages link it. It is not in
`extra-packages` and it has no miner.

The dconf settings from PR #209 stay as a second layer. If a later Guix or
Home Manager change installs LocalSearch again, the miner still does not crawl.
`dconf.settings."org/freedesktop/tracker3/miner/files"` in
`modules/worldofgeese.nix` sets these keys:

- `crawling-interval = -2`: the miner never crawls.
- `enable-monitors = false`: the miner adds no inotify watches.
- `index-recursive-directories` and `index-single-directories` are `@as []`.
  Home Manager dconf needs `lib.hm.gvariant.mkEmptyArray lib.hm.gvariant.type.string`
  for an empty list, because a bare `[ ]` has no GVariant type.
- `index-removable-devices = false` and `index-optical-discs = false`.

- **Reason**: on 2026-11-30 we measured that `localsearch-3` 3.10.2 read 14 GB
  to index `$HOME`, which holds a 163 GB phone backup. After `~/.cache/tracker3`
  was deleted on 2026-11-28, the extractor crash-looped once per second for 28 h.
  It wrote about 56,000 respawns into `~/.local/state/shepherd/dbus.log` with the
  error "Could not open sqlite3 database". Nautilus is not usually open, so
  nothing uses the index.
- **Check**: after `just deploy-mahakala-system`, run
  `ls /run/current-system/profile/share/dbus-1/services | grep -iE 'localsearch|tracker3'`.
  The output must be empty. `pgrep -a localsearch` must show no process.
  The `org.freedesktop.Tracker3.Miner.Files` GSettings schema came from the
  same package, so `gsettings get` on it can report "No such schema".
- **Beads**: `home-manager-o0hn` (dconf), `home-manager-vopp` (package).

### mahakala desktop: Folio is the file manager and the Open/Save dialog

Folio 0.7.5 (https://github.com/omacom/folio) is Omarchy's file manager.
It does not crawl the home folder in the background.
The `nixarchy` flake input stays at rev `20c1f82c`, and that rev has no Folio.
The `nixarchy-folio` flake input in `flake.nix` is a second pin of nixarchy.
It exists only for `packages.x86_64-linux.folio`.
When the `nixarchy` pin moves past `pkgs/apps/folio.nix`, delete `nixarchy-folio`.
`pkgs.folio` in nixpkgs is a different notes app, so the repository does not use it.

`nixarchy-folio` follows this flake's `nixpkgs`.
No binary cache that mahakala uses holds Folio, so Folio builds locally.
With the input's own nixpkgs, the build fetched 471 MiB, mostly a second Qt 6.
With this flake's nixpkgs, the build fetched 65 MiB.
The Home Manager generation grew by 68 MiB.

`modules/omarchy.nix` sets these items:

- `home.packages` gets `lib.hiPrio folio`. Folio and Nautilus both ship
  `share/dbus-1/services/org.freedesktop.FileManager1.service`. Folio's copy
  wins. Nautilus stays installed.
- `xdg.dataFile` links `org.freedesktop.impl.portal.desktop.folio.service` and
  `org.freedesktop.FileManager1.service` into `~/.local/share/dbus-1/services`.
  The session bus does not read `home-path/share/dbus-1/services`.
  `$XDG_DATA_HOME/dbus-1/services` is a standard session service directory.
- `~/.config/xdg-desktop-portal/hyprland-portals.conf` adds
  `org.freedesktop.impl.portal.FileChooser=folio`. The portal frontend finds
  `folio.portal` in `home-path/share`, because its `XDG_DATA_DIRS` starts there.
- `home.activation.omarchyGuixFolio` writes a block between
  `-- BEGIN home-manager folio` and `-- END home-manager folio`.
  In `~/.config/hypr/bindings.lua`, SUPER+SHIFT+F opens Folio.
  SUPER+ALT+SHIFT+F opens Nautilus, which is the fallback for drag and drop.
  In `~/.config/hypr/hyprland.lua`, the block floats windows with the class
  `folio-chooser`. Omarchy 4.5.0 binds SUPER+F to Full screen, not to a file
  manager, so the block does not change SUPER+F.

Guix Home owns `~/.config/mimeapps.list`.
Thus `inode/directory . folio.desktop` is in the
`home-xdg-mime-applications-service-type` defaults in
`guix/home-configuration.scm`, not in Home Manager `xdg.mimeApps`.

- **Reason**: Folio is the Omarchy default, and it does not index `$HOME`.
  GTK apps had no Folio dialog, because FileChooser went to the gtk backend.
- **Check**: after `just deploy-mahakala-hm-only` and
  `just deploy-mahakala-guix-only`, `xdg-mime query default inode/directory`
  must print `folio.desktop`. Reload the session bus with
  `busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ReloadConfig`.
  Then stop `xdg-desktop-portal`, and D-Bus starts it again on the next call.
  `GTK_USE_PORTAL=1 zenity --file-selection` must open a window with the class
  `folio-chooser` in `hyprctl clients -j`.
- **Bead**: `home-manager-hsh8`.

### mahakala boot: one password, and agent reboots

`/boot` is inside the LUKS1 root (`cryptroot`), so GRUB asks for the disk
passphrase. Guix passes GRUB's volume key to the initrd through
`(proc)/luks_script`, so the initrd does not ask again. GDM autologs in
`worldofgeese` (`guix/system.scm`, `gdm-configuration`). A cold boot therefore
needs the passphrase once. Autologin gives the GNOME keyring no password to
unlock with, so on 2026-11-02 the `login` and `Default_keyring` keyrings were
re-keyed to an empty password (`ChangeWithMasterPassword` over the Secret
Service). They now open at login without a prompt and are stored unencrypted
in `~/.local/share/keyrings`; LUKS protects them at rest. gnome-keyring 48
crashes when it has to show a gcr prompt, so a keyring that needs a password
again cannot be unlocked from the GUI. Re-key it the same way.

The GRUB menu is hidden: `bootloader-configuration` sets `(timeout 0)`, and
`grub-efi-hidden-menu-bootloader` in `guix/system.scm` adds
`set timeout_style=hidden` to the generated `grub.cfg`, because Guix has no
field for it. GRUB boots the default entry straight after the passphrase and
checks for keys once. Hold Shift, or press Esc or F4, while it starts to get
the menu (old generations, for example).

An agent can reboot to the desktop without the user. `sudo agent-unlock
reboot` (`guix/agent-unlock.sh`, package `agent-unlock`) performs these steps:

1. It writes a random 64-byte key into LUKS slot 7. It uses the volume key of
   the open mapping, so no passphrase is needed.
2. It copies that key to `/boot/efi/EFI/agent-unlock/key`.
3. It builds a standalone GRUB image at `/EFI/agent-unlock/grubx64.efi`. That
   image tries the key, falls back to the normal passphrase prompt, and then
   loads Guix's `grub.cfg`.
4. It creates an `Agent unlock` boot entry with `--create-only`, so the entry
   never enters `BootOrder`.
5. It sets `BootNext` to that entry and reboots.

The one-shot `agent-unlock` Shepherd service runs `agent-unlock cleanup` on
every boot. It removes slot 7 and shreds the ESP key, so each key opens the
disk at most once. It also writes `/run/agent-unlock/boot-mode`: `agent` when
slot 7 or the ESP key was still present, `interactive` otherwise. The firmware's
`BootCurrent` is not used, because this Dell reported `0000` (a stale Garuda
entry) after a verified `BootNext` agent boot.

On a host with `/etc/agent-unlock`, the patched Omarchy lock screen
(`modules/omarchy.nix`, `agentBootLockCheck`) locks once per boot unless the
mode reads `interactive`. A missing mode locks, so the check fails closed.
The session user releases only that lock with `just mahakala-session-unlock`
(`omarchy-shell lock unlock`) over tailnet SSH. `just mahakala-agent-reboot`
is the whole reboot. That call returns `denied` for any other lock.

Tradeoffs:
- Between arming and the next boot, the key is readable on the FAT ESP.
- GRUB tries slot 0's slow PBKDF before slot 7.

Slot 0, the user's passphrase, is never modified.

Deep sleep is the default (`mem_sleep_default=deep`). Overnight S3 drained
about 98 mAh/h.

The kernel boots with `mitigations=off` (`guix/system.scm`,
`kernel-arguments`). The user explicitly chose speed over security on
2026-11-28. On this i7-8565U (Whiskey Lake) the argument turns off
retbleed=IBRS, spectre_v2 IBRS, the MDS and MMIO clear-CPU-buffers, the SSB
prctl and the other CPU vulnerability mitigations. Those cost most on
syscall- and context-switch-heavy work such as builds and agent tool loops.
The accepted risk: a local process or JavaScript in a browser can use a
speculative-execution attack to read kernel or other-process memory. The
argument applies only after `just deploy-mahakala-system` and a reboot; check
it with `grep . /sys/devices/system/cpu/vulnerabilities/*`. To revert, delete
`mitigations=off` from the kernel arguments, redeploy and reboot.

After a reported S3 resume, two-finger scrolling stopped while pointer
movement and clicks worked. Raw input showed two finger contacts, while
libinput classified the second as a palm (`palm detected (tool-palm)`).
A manual unbind and rebind of the touchpad restored scrolling on 2026-11-16.
This observation does not establish where the fault originates or rule out
power settings. TLP runtime PM and deep sleep remain unchanged.

`guix/system.scm` installs `guix/touchpad-resume.scm` as an elogind
`system-sleep` hook. On `post` it unbinds and rebinds matching
`0018:06CB:76AF.*` HID devices only when they are bound to `hid-multitouch`.
Missing devices, a different driver, and failed sysfs writes cause a nonzero
exit with an error. The hook takes effect after
`just deploy-mahakala-system`; an actual suspend/resume with the hook has not
yet been verified.

### Sustained power limit, EPP and frequency cap (mahakala)

Dell firmware caps sustained package power through
`/sys/class/powercap/intel-rapl-mmio:0/constraint_0_power_limit_uw`
(`long_term`) at 15 W. The MSR PL1 of 51 W has no effect. Measured on
2026-11-28 with stress-ng matrixprod, 8 threads for 90 s on AC: 15 W ran at
2400 MHz, 73C, 3042 ops/s; 20 W at 2800 MHz, 87C, 3987 ops/s (+31%); 25 W at
3000 MHz, 90C, 3964 ops/s, which is thermal-bound and no faster than 20 W.

`guix/system.scm` defines the limit once per power source, together with the
undervolt arguments (`%undervolt-arguments`). `%sustained-power-limit-ac-uw`
is 20000000 (20 W). `%sustained-power-limit-bat-uw` is 15000000 (15 W), which
is the Dell battery default. `set-sustained-power-limit` reads
`/sys/class/power_supply/AC/online`. If the file contains `1`, the script
writes the AC value. In all other cases, the script writes the battery value.
Three paths run the script, because firmware may restore 15 W on AC:

- at boot, the `cpu-undervolt` one-shot service applies the undervolt, waits
  up to 10 s for the powercap file and runs `set-sustained-power-limit`;
- after S3 resume, the elogind `system-sleep` hook `cpu-power-resume-reapply`
  re-applies the undervolt (MSR 0x150 may reset on S3) and the limit on
  `post`;
- on AC plug and unplug, `90-cpu-power-limit-ac.rules` matches
  `ACTION=="change", SUBSYSTEM=="power_supply", KERNEL=="AC"` and runs the
  same script by absolute store path. The script then writes the value for
  the new AC state.

`set-sustained-power-limit` fails softly: a missing or unwritable file is
logged to stderr and the script exits 0. Check the value with
`cat /sys/class/powercap/intel-rapl-mmio:0/constraint_0_power_limit_uw`
after boot, resume and an AC change. Expect `20000000` on AC and `15000000`
on battery. Resume and AC-change
behaviour has not been verified on the deployed system yet.

TLP sets the HWP energy performance preference on AC to 64 instead of
`balance_performance` (128). For a bursty
50 ms single-thread task after 300 ms idle, the median fell from about
44-57 ms to about 22 ms, and idle package power on AC rose from about 4 W to
about 7 W. `performance` (0) reached about 19 ms but idles at 12-17 W and runs
hotter, so it was rejected. `hwp_dynamic_boost` made no difference. Check with
`cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference`
(expect `64` on AC and `80` on battery).

On battery, TLP sets the preference to 80 (`energy-perf-policy-on-bat` and
`cpu-energy-perf-policy-on-bat`). Measured on 2026-11-29 (bead
`home-manager-vq51`) unplugged, at 80% charge and 60% brightness, with the
same 300k-iteration Python burst every 150 ms:

- `balance_performance`: burst p50 54.8 ms, p99 63.0 ms, idle package
  about 3.6 W;
- EPP 64: burst p50 24.1 ms, but idle package 8.8 W instead of about 4 W,
  so it was rejected for battery;
- EPP 96 and EPP 112: burst p50 45.9 ms and 50.7 ms;
- EPP 80 (chosen): burst p50 24.2 ms, p99 47.5 ms.

Back-to-back idle A/B runs showed that EPP 80 costs about 0.1-0.5 W (about
3%) more battery draw than `balance_performance`. EPP 80 halves the burst
latency for that cost.

TLP also caps the scaling maximum at 3.8 GHz on AC and on battery
(`cpu-scaling-max-freq-on-ac 3800000` and `cpu-scaling-max-freq-on-bat
3800000`, which TLP writes as `CPU_SCALING_MAX_FREQ_ON_AC` and
`CPU_SCALING_MAX_FREQ_ON_BAT`).
On AC, 4.6 GHz single-core turbo spikes reached 100C and tripped PROCHOT:
about 250-600 throttle events per 20 s of interactive bursts, even with the
fans at 7300 rpm. Measured on 2026-11-29 (bead `home-manager-vq51`) with a
300k-iteration Python loop every 150 ms (burst), the same plus two stress-ng
CPU workers at 40% (busy), and stress-ng matrix with 8 workers for 60 s
(sustained):

- uncapped 4.6 GHz (PL1 20 W, EPP 64): cool p50/p95/p99 19.6/54.3/73.9 ms,
  247 burst throttle events, 618 busy, hot p99 61.9 ms;
- PL1 15 W with EPP `balance_performance`: cool p50 31.9 ms, busy p99 121 ms,
  hot p99 145.7 ms, sustained throughput -12%;
- 3.6 GHz: 0 burst throttles but cool p50 about 26 ms;
- 4.0 GHz: cool p50 19.7 ms, hot p99 33.6 ms, 8 busy throttle events;
- 3.8 GHz (chosen): cool 21.3/28.3/29.0 ms, busy p99 42.5 ms, hot p99
  39.4 ms, 0 burst throttles, 13262 ops/s sustained, the best of all runs;
- thermald `--adaptive` (DPTF tables): dropped PL1 to 11 W, busy p99 1782 ms
  and halved sustained throughput, so it was rejected.

PL1 20 W and EPP 64 stay as they are on AC. Battery uses the same cap. Check
with `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq` (expect
`3800000`) and `cat /sys/devices/system/cpu/cpu0/thermal_throttle/core_throttle_count`
before and after a burst workload.

To revert, set `%sustained-power-limit-ac-uw` to 15000000 or remove the three
users of `set-sustained-power-limit`. Set the four `*-energy-perf-policy-*`
fields back to `balance_performance`. Remove `cpu-scaling-max-freq-on-ac` and
`cpu-scaling-max-freq-on-bat`. Then run `just deploy-mahakala-system`.

### Desktop and batch cgroups (mahakala)

mahakala has 16 GB of RAM, and agent work can ask for about 18 GB. On
2026-11-30 at 05:22:09, memory pressure swapped out the compositor. Beeper
(1.6 GB) started during agent nix evaluations. Memory PSI "some" was 62%,
with 27.6k swap-ins in one second. Hyprland took 1,739 major faults, and
quickshell took 960. The UI paused (bead `home-manager-v2rn`).

The root Shepherd service `desktop-cgroups` in `guix/system.scm` runs the
Guile program `desktop-cgroups-program`. At start, the program does these
steps:

- It makes `/sys/fs/cgroup/desktop` with `memory.low` 1200M and
  `cpu.weight` 200.
- It makes `/sys/fs/cgroup/batch` with `memory.high` 6G, `cpu.weight` 30 and
  `cpu.idle` 1. `cpu.idle` 1 puts the batch group in SCHED_IDLE (bead
  `home-manager-6l4p`). The kernel ignores `cpu.weight` while `cpu.idle` is 1,
  and it refuses a `cpu.weight` write with EINVAL. So the program writes
  `cpu.weight` only while `cpu.idle` is not 1. The kernel keeps the weight,
  and the weight applies again if `cpu.idle` goes back to 0.
- It writes 1000 to `/sys/kernel/mm/lru_gen/min_ttl_ms`. MGLRU then keeps
  the working set of the last second in memory.

Then the program reads `/proc` once each second and moves processes by
`/proc/PID/comm`. It reads the comm of new pids each second, and of all pids
each tenth second, because an exec changes the comm but not the pid. The
loop measured about 0.5% of one CPU. A first version that read two files for
each pid each second used 4.9%.

- Hyprland, quickshell, Xwayland, the xdg-desktop-portal processes, pipewire
  and wireplumber go to `desktop`.
- `pi`, `nix`, `nix-daemon`, `guix-daemon`, decapod and headroom go to
  `batch`. Their children start in `batch` too.
- Any other process in `desktop` goes back to `/sys/fs/cgroup/c1`. That is
  an application that the compositor started.

The program moves a process only from the root cgroup, a login-session
cgroup (`/cN`) or `desktop`. Podman containers keep their own cgroups. The
prototype moved the headroom process out of its container cgroup into
`batch`, and the container memory cap then had no effect.

The service starts at boot and does not wait for `user-processes`. cgroup v2
charges a page to the cgroup that allocated it, and the charge does not move
with the process. So Hyprland must be in `desktop` before it allocates
memory. A login through GDM comes many seconds after boot.

Measured on 2026-11-30 with the same rules in a prototype and a 7 GiB memory
hog: desktop major faults fell from 295 to 0, stall seconds from 37 to 16, and
the memory PSI peak from 64% to 42%. Later A/B pairs were confounded, because
memory was already free.

The perf-lab autoresearch ran 40 experiments for `cpu.idle` 1
(`~/perf-lab/FINDINGS.md`). Compared to the deployed baseline, the repeated
results were:

| Metric | `cpu.idle` 1 | Baseline |
| --- | --- | --- |
| ui_p50 | 6.52–6.64 ms | 7.20–7.83 ms |
| ui_max | 49.9–60.3 ms | 56.0–78.4 ms |
| cold sweep | 41.2–44.0 ms | 47.3–51.2 ms |
| batch throughput | 16.6k–18.0k | 15.1k–16.9k |

The result held with a 10 GiB memory hog. Memory knobs, `cpu.weight` changes,
`cpu.max` quotas and BORE knobs did not help. Trade-off: batch work (nix,
guix-daemon, pi, decapod) gets only spare CPU. If the desktop uses all CPU,
batch work almost stops.

From 2026-11-30 until mahakala stopped Headroom on 2026-12-01, the headroom
container on mahakala ran with `--memory 768m`,
`--memory-swap 1536m`, `--cpus 2` and `--cpu-shares 300`
(`guix/home-configuration.scm`). crun writes these as `memory.max` 768M,
`memory.swap.max` 768M, `cpu.max` `200000 100000` and `cpu.weight` 39 in the
container cgroup. The default `cpu.weight` is 100. gateway.json `headroom.memory` (4g) still
applies to M-02877.

Inspect:

- `sudo herd status desktop-cgroups` and `/var/log/desktop-cgroups.log`.
- `cat /sys/fs/cgroup/desktop/cgroup.procs`, then read each `/proc/PID/comm`.
  Expect the Hyprland, quickshell, Xwayland, portal and pipewire pids.
- `cat /sys/fs/cgroup/desktop/memory.current` and
  `cat /sys/fs/cgroup/desktop/memory.events`. A `low` count above 0 means
  that reclaim went below the protection.
- `cat /sys/fs/cgroup/batch/memory.stat` and
  `cat /sys/fs/cgroup/batch/memory.events`. The `high` count shows how often
  batch work was throttled at 6G.
- `cat /sys/kernel/mm/lru_gen/min_ttl_ms`. Expect `1000`.
- `cat /sys/fs/cgroup/batch/cpu.idle`. Expect `1`.
- `podman inspect headroom --format '{{.HostConfig.Memory}}'`. Expect
  `805306368`.

Disable:

1. Run `sudo herd stop desktop-cgroups`. The cgroups and their limits stay.
2. To remove the limits now, write `max` to `batch/memory.high`, `0` to
   `batch/cpu.idle` and `0` to `desktop/memory.low`.
3. To disable it for good, delete the `desktop-cgroups` service from
   `guix/system.scm` and run `just deploy-mahakala-system`. After a reboot,
   the cgroups are gone.

### Rex terminal multiplexer (workstations and servers)

Superlogical's Rex replaces `herdr` and `herdr-core` across all hosts:
- Workstations (`M-02877` and `mahakala`) enable `programs.rex.enable = true` in
  `modules/shared-devtools.nix` via `inputs.rex.homeManagerModules.default`,
  installing `rex`, `rex-open`, `xterm-rex` terminfo (`~/.terminfo`), and the
  SSH `TERM` fallback guard (`~/.ssh/config` include). `services.rex.enable`
  stays off because it is Linux systemd-only (not applicable to macOS launchd or
  mahakala's Guix Shepherd).
- `M-02877` additionally installs the `rex-app` Homebrew cask in
  `modules/M-02877/darwin.nix` for the native macOS app and bundled server.
- NixOS servers (`paphos` and `oracle`) install `inputs.rex.packages.<system>.rex`
  via `modules/server.nix` so remote Rex sessions attach over SSH
  (`ssh://kypris@paphos`, `ssh://nixos@oracle`) using the user's personal Rex
  server without opening any new firewall ports.
- Run `rex skill setup` on a workstation after deploying to install Rex's agent
  skill into local coding agents.

### adb reaches the Android phone over wireless debugging (mahakala)

The `adb` program comes from `android-tools` in `modules/shared-devtools.nix`.
The phone is a tailnet peer, so its address is the tailnet IP or the MagicDNS
name. Wireless debugging must be on in the Android developer options. Pairing
happens once with `adb pair <address>:<pairing-port> <code>`, and the phone
keeps the authorized key after that. A stable port needs one `adb tcpip 5555`
call, and that setting resets on every reboot. No one has tested these steps on
the phone.

### Node connect timeout for dual-stack hosts (mahakala)

The `additional-env-vars-service` in `guix/home-configuration.scm` exports
`NODE_OPTIONS=--network-family-autoselection-attempt-timeout=2000`. If
`NODE_OPTIONS` already has a value, the flag is added after that value.
The Guix Home login environment reaches Hyprland and every terminal shell,
so every pi process and the billion-context acp-proxy get the flag.

Node's Happy Eyeballs gives each address 250 ms by default. If the RTT is
longer (a saturated uplink), connects to dual-stack hosts such as
`opencode.ai` fail with `ETIMEDOUT`. The acp-proxy then opens its circuit,
and agents on that provider stall. On 2026-11-30, `node -e fetch(...)`
failed 3/3 with `ETIMEDOUT`. With the flag, it returned 200. Processes that
started before the deploy keep their old environment until they restart.
Upstream: https://github.com/ranxianglei/billion-context/issues/8065.

### Tuwunel auto-update on Fly.io

`.github/workflows/tuwunel-update.yml` runs `scripts/tuwunel-auto-update.sh`
on the hourly schedule (`37 * * * *`) and on `workflow_dispatch`. The
workflow checks out `main` and installs flyctl 0.5.40 with the official
`superfly/flyctl-actions/setup-flyctl@bbcd1a56a152a17ba6a0f72011ea586b7364cbaa`
action. That action installs only `flyctl`, not the `fly` alias, so the step
sets `FLY_BIN=flyctl`. The step gets `FLY_API_TOKEN` from the
`tuwunel-updater` environment. The script compares the linux/amd64 digest of
`ghcr.io/matrix-construct/tuwunel:latest` with the `image_ref.digest` of the
`lustrous-feather-1225` Machine in the `swans-matrix` app. It runs
`flyctl machine update` only when the digest changed, then checks the new
digest and every Machine health check. The script accepts `TUWUNEL_APP`,
`TUWUNEL_MACHINE_NAME`, `TUWUNEL_IMAGE` and `FLY_BIN` overrides for those
defaults.

## Service Level Objectives
| SLI | SLO Target | Measurement Window | Owner |
|---|---|---|---|
| Availability | 99.9% | 30d | TBD |
| P95 latency | TBD | 7d | TBD |
| Error rate | < 1% | 7d | TBD |

## Monitoring
| Signal | Metric | Threshold | Alert |
|---|---|---|---|
| Traffic | requests/sec | baseline drift | warn |
| Latency | p95/p99 | threshold breach | page |
| Reliability | error ratio | threshold breach | page |
| Saturation | cpu/memory/queue depth | sustained high | page |

## Health Checks
- Liveness:
- Readiness:
- Dependency health:
- Synthetic transaction:

## Incident Response
- Detection:
- Triage:
- Mitigation:
- Communication:
- Post-mortem:

## Rollout Strategy
- Blue/green deployment:
- Canary release:
- Rolling update:
- Feature flags:

## Capacity Planning
- Traffic patterns:
- Resource utilization:
- Scaling triggers:

## Logging
Use structured logging (pino/winston) with request_id, actor, latency_ms, and error_code fields.

## Runbook
### Detect
- Signals that indicate the service/workflow is unhealthy: a deploy
  (`just deploy-darwin`, usually via topgrade) prints repeated
  `substituter 'https://cache.nixos.org' is disabled`, the `failed` copy count
  climbs, and the build total jumps far past normal (4100 instead of ~400).
- Dashboards, logs, and evidence locations: the deploy's terminal output;
  `nix build --dry-run .#darwinConfigurations.M-02877.system` gives the true
  built/fetched counts on a healthy connection.

### Triage
- First bounded checks: `curl -w '%{http_code}' https://cache.nixos.org/nix-cache-info`
  over IPv4 and IPv6, then the dry-run above.
- How to distinguish code, dependency, data, and capacity failures: if the
  cache answers and the dry-run shows a normal count, the cause was a transient
  fetch failure. Lix disables a whole substituter after one request exhausts
  `download-attempts`, and `fallback = true` then queues every missing path for
  a local build. Paths still being queried on the lower-priority caches
  (Cachix, numtide) are a symptom, not a second fault.
- Who owns the decision to continue, roll back, or stop: the operator.

### Mitigate and Recover
- Safe mitigation: cancel the deploy. Pre-build the closure as the trusted user
  with `nix build --no-link --fallback --option download-attempts 5
  .#darwinConfigurations.M-02877.system`, then rerun the deploy, which only has
  to activate.
- Rollback or forward-fix trigger: forward fix. `download-attempts` is 5 in
  `modules/M-02877/darwin.nix` so a single blip is retried instead of disabling
  the cache. The 20s stall timeout still bounds a bad NAR.
- Data repair/replay procedure: none. The store is content-addressed and a
  cancelled deploy leaves the active system unchanged.
- Verification required after recovery: `/etc/nix/nix.conf` shows
  `download-attempts = 5`, and the deploy log has no `is disabled` lines.

### OpenClaw Control UI unreachable from mahakala
- Detect: the `OpenClaw` launcher opens a browser that never paints, or the
  Control UI shows "Couldn't connect to loving-kypris.hound-celsius.ts.net".
- First bounded checks (in this order):
  1. `curl -fsS -o /dev/null -w '%{http_code}\n' https://loving-kypris.hound-celsius.ts.net/`
     from mahakala -- `200` means the tailnet ingress is fine and the problem is
     auth or pairing, anything else means ingress.
  2. On loving-kypris: `systemctl --user is-active openclaw-gateway socat-proxy`,
     `ss -ltn | grep 18790`, `tailscale serve status` (must show the 443 proxy to
     `http://127.0.0.1:18790`), and
     `podman exec openclaw-gateway curl -fsS http://127.0.0.1:18789/readyz`.
  3. `journalctl --user -u openclaw-gateway -n 100` for `OpenClaw config is
     invalid` (`status=78/CONFIG`: `gateway.publicOrigin` must be **https** for
     anything but localhost) or the state-lock message.
- Mitigate: re-apply `tailscale serve --bg --https=443 http://127.0.0.1:18790`
  if serve config was lost; `systemctl --user reset-failed
  openclaw-gateway && systemctl --user restart openclaw-gateway` after a crash
  loop. Never delete lock files by hand -- use
  `openclaw gateway recover-lock --confirm <fingerprint>` in a one-off container
  on the gateway's volume.
- Auth vs pairing: a fresh browser is a *new device*. Approve it with
  `openclaw devices approve <request-id>` (`openclaw devices list` shows the
  pending request and the requesting tailnet IP).
- Verification after recovery: `/readyz` returns
  `{"ready":true,"coreReady":true,"failing":[]}` and the Control UI renders the
  session list.

### Agent Tincan client upgrades
- `modules/tincan-upgrade.sh` runs every 6 hours: mahakala's `tincan-upgrader`
  Shepherd service (log `~/.local/state/tincan-upgrader.log`) and M-02877's
  `com.dktaohan.tincan-upgrade` launchd agent (log
  `~/.local/state/tincan-upgrade.log`), plus topgrade's "Agent Tincan" step.
- Check: `tincan upgrade --check` names the installed and the relay's version.
  After a version change the script restarts `tincan-listen-*` Shepherd
  services and `com.agenttincan.listen.*` launchd agents; `tincan mcp` servers
  pick up the new build only when their app reloads them.
- Failure: a failed upgrade keeps the installed binary and exits 1; the next
  run retries. Run the script by hand to see the relay error.

## Release and Migration Readiness
- [ ] Release artifact and schema versions are identified.
- [ ] A breaking change has an explicit migration trigger and agent instruction.
- [ ] Migration is idempotent and repeat-run behavior is tested.
- [ ] Backup, restore, rollback, and post-migration verification are documented.
- [ ] Rollout can be halted before the blast radius expands.

## Secrets Management
| Secret | Source | Rotation | Consumer |
|---|---|---|---|
| External service auth material | managed runtime configuration | periodic | runtime services |
| Artifact signing material | managed signing service/local secure store | periodic | release pipeline |

## Security Testing
| Test Type | Cadence | Tooling |
|---|---|---|
| SAST | each PR | language linters/scanners |
| Dependency scan | each PR + weekly | supply-chain tools |
| DAST/pentest | scheduled | external/internal |

## Trust-Boundary Inventory
| Boundary | Principal/Input | Authority Granted | Validation | Audit Evidence | Failure Default |
|---|---|---|---|---|---|
| User/agent -> entrypoint | | | | | deny/reject |
| Entrypoint -> core | | | | | deny/reject |
| Core -> persistence | | | | | fail closed/transaction rollback |
| Runtime -> external dependency | | | | | timeout/degrade |

## Agent and Automation Safety
- Prompt/configuration text is treated as untrusted input until evaluated by
  the repository's policy gate.
- Automation must not infer authorization, ownership, or a migration approval
  that is not present in the governed context.
- Sensitive artifacts, credentials, and untrusted attachments are not executed
  or imported as instructions.
- Every privileged mutation has an actor, scope, and durable evidence trail.

## Security Change Review
- [ ] New inputs and outputs are classified.
- [ ] Trust boundaries and privilege changes are documented.
- [ ] Abuse cases cover spoofing, tampering, disclosure, denial of service, and
  privilege escalation as applicable.
- [ ] Secret handling, redaction, retention, and deletion were re-checked.
- [ ] Supply-chain and provenance implications are recorded.

## Compliance and Audit
- Regulatory scope:
- Audit evidence location:
- Exception process:

## Pre-Promotion Security Checklist
- [ ] Threat model updated for changed surfaces.
- [ ] Auth/authz tests pass.
- [ ] Dependency vulnerability scan reviewed.
- [ ] No unresolved critical/high security findings.

## Flake Input Updates

The nightly bump (`scripts/bump-flake-inputs.sh`) rewrites this section. On 2026-12-24 it changed 64 nodes of `flake.lock`.

| Node | Before | After |
|---|---|---|
| `ai-mirror` | 3a514e1 (2026-12-03) | c25879d (2026-12-23) |
| `ai-mirror_2` | 3a514e1 (2026-12-03) | c25879d (2026-12-23) |
| `crucible-src` | 63a7af1 (2026-11-30) | 29580fb (2026-12-23) |
| `darwin` | 7204741 (2026-12-12) | 193967a (2026-12-24) |
| `decapod` | v0.200.0 (3a54f57, 2026-12-22) | v0.201.1 (ad40b8f, 2026-12-24) |
| `den` | 4b2873a (2026-12-12) | 614dec5 (2026-12-24) |
| `devenv` | 228d422 (2026-12-11) | 16e9fae (2026-12-20) |
| `devshell` | 255a2b1 (2026-01-19) | 9e29c63 (2026-10-13) |
| `devshell_2` | 255a2b1 (2026-01-19) | 9e29c63 (2026-10-13) |
| `doomemacs` | c5b45bd (2026-12-11) | 49213b4 (2026-12-12) |
| `emacs-overlay` | fce2566 (2026-12-12) | 58630e6 (2026-12-22) |
| `ewm` | 6843b67 (2026-12-11) | 712d021 (2026-12-22) |
| `flake-parts_5` | 250481a (2026-01-05) | 63bf28d (2026-12-01) |
| `flake-parts_7` | 250481a (2026-01-05) | 63bf28d (2026-12-01) |
| `helium` | 8d7d83c (2026-12-10) | 9db24f8 (2026-12-18) |
| `home-manager` | 0b24159 (2026-12-12) | 4614124 (2026-12-24) |
| `home-manager_10` | 84b10ba (2026-11-30) | e2161c5 (2026-12-15) |
| `home-manager_6` | 84b10ba (2026-11-30) | e2161c5 (2026-12-15) |
| `llm-agents` | 58a16a3 (2026-12-12) | c65f6be (2026-12-24) |
| `mcp-nixarchy` | v3.2.1 (a3059f3, 2026-10-25) | v3.3.0 (6ef0233, 2026-12-23) |
| `mcp-nixarchy_2` | v3.2.1 (a3059f3, 2026-10-25) | v3.3.0 (6ef0233, 2026-12-23) |
| `mcp-servers-nix` | ef44673 (2026-12-09) | 93a3ddd (2026-12-18) |
| `mcp-servers-nix_2` | ef44673 (2026-12-09) | 93a3ddd (2026-12-18) |
| `microvm` | b3d2fae (2026-12-01) | 030f225 (2026-12-18) |
| `microvm_2` | b3d2fae (2026-12-01) | 030f225 (2026-12-18) |
| `nix` | a518f70 (2026-12-03) | fcefd04 (2026-12-14) |
| `nix-doom-emacs-unstraightened` | 99888a9 (2026-12-12) | 8fafc60 (2026-12-22) |
| `nix-skills` | 0ef9aeb (2026-09-23) | f5c8e8b (2026-09-24) |
| `nix-skills_2` | 0ef9aeb (2026-09-23) | f5c8e8b (2026-09-24) |
| `nixarchy` | 8db8117 (2026-12-12) | b62228a (2026-12-24) |
| `nixarchy-devenv` | e1c7180 (2026-10-20) | 0d56f9c (2026-11-19) |
| `nixarchy-devenv_2` | e1c7180 (2026-10-20) | 0d56f9c (2026-11-19) |
| `nixarchy-distrobox` | cfa684f (2026-10-20) | 431b3b2 (2026-11-19) |
| `nixarchy-distrobox_2` | cfa684f (2026-10-20) | 431b3b2 (2026-11-19) |
| `nixarchy-flatsnap` | e9532c3 (2026-10-20) | d266d7f (2026-11-20) |
| `nixarchy-flatsnap_2` | e9532c3 (2026-10-20) | d266d7f (2026-11-20) |
| `nixarchy-folio` | 8db8117 (2026-12-12) | b62228a (2026-12-24) |
| `nixarchy-ghtui` | cdc49ac (2026-11-23) | 21cdd23 (2026-11-23) |
| `nixarchy-ghtui_2` | cdc49ac (2026-11-23) | 21cdd23 (2026-11-23) |
| `nixarchy-hyprsettngs` | 367ca99 (2026-10-20) | e5d86e9 (2026-11-19) |
| `nixarchy-hyprsettngs_2` | 367ca99 (2026-10-20) | e5d86e9 (2026-11-19) |
| `nixarchy-menu` | cfb4fc1 (2026-10-20) | ed3e22c (2026-12-23) |
| `nixarchy-menu_2` | cfb4fc1 (2026-10-20) | ed3e22c (2026-12-23) |
| `nixarchy-pkg` | 08be59b (2026-11-17) | 4093994 (2026-12-02) |
| `nixarchy-pkg_2` | 08be59b (2026-11-17) | 4093994 (2026-12-02) |
| `nixarchy-podman` | e1aaf12 (2026-10-20) | 20cbdf7 (2026-11-20) |
| `nixarchy-podman_2` | e1aaf12 (2026-10-20) | 20cbdf7 (2026-11-20) |
| `nixi` | 39af9e3 (2026-10-23) | cd510c8 (2026-12-24) |
| `nixi-companion` | 9aff36f (2026-11-06) | b035363 (2026-12-24) |
| `nixi-companion_2` | 9aff36f (2026-11-06) | b035363 (2026-12-24) |
| `nixi_2` | 39af9e3 (2026-10-23) | cd510c8 (2026-12-24) |
| `nixpkgs-lib_2` | 2075416 (2025-12-14) | 052e13f (2026-11-29) |
| `nixpkgs-lib_4` | 2075416 (2025-12-14) | 052e13f (2026-11-29) |
| `nixpkgs-python315` | aa99475 (2026-12-10) | 1e69be9 (2026-12-17) |
| `nixpkgs_2` | 81aaf40 (2026-12-05) | 1e69be9 (2026-12-17) |
| `nixpkgs_6` | a349d4b (2026-12-09) | 23bf328 (2026-12-16) |
| `nixpkgs_8` | aa99475 (2026-12-10) | 1e69be9 (2026-12-17) |
| `omarchy` | v4.6.1 (9cf54d3, 2026-12-09) | v4.6.2 (ce72105, 2026-12-22) |
| `omarchy_2` | v4.6.1 (9cf54d3, 2026-12-09) | v4.6.2 (ce72105, 2026-12-22) |
| `rust-overlay_3` | 50e7fb5 (2026-12-11) | 1d4d0e1 (2026-12-24) |
| `sops-nix` | c60841d (2026-12-05) | 031cadb (2026-12-08) |
| `sops-nix_2` | c60841d (2026-12-05) | 031cadb (2026-12-08) |
| `zen-browser` | 07fce4a (2026-12-08) | 4e50f85 (2026-12-16) |
| `zen-browser_2` | 07fce4a (2026-12-08) | 4e50f85 (2026-12-16) |

## Limited NAS Recovery Evidence

The procedure is in `scripts/fleet-maintenance/README.md`. Bead `home-manager-zym` records the private deployment evidence. The first checkpoint passed native Restic `check --read-data` and a byte-identical archive restore on 2026-11-01. Three restored SQLite databases passed `PRAGMA quick_check`. The archive also contained all 14 PostgreSQL exports. These results do not prove a full NAS or application rebuild.

The organization recovery key has a separate copy in the Mac Keychain. The source receipt, encrypted snapshot, restore result, and key reference must describe the same repository. The operator deleted both owned NAS runs and the plaintext archive on loving-kypris after the restore passed. The encrypted snapshot remains.

The new recurring job stays disabled until each run prepares fresh source data and checks its age and identity. Existing backup jobs and native updaters remain unchanged. A successful timer exit alone does not prove current firmware or successful application after a reboot.

Swamp authentication passed with the supplied API key through `SWAMP_API_KEY_FILE`. The private key file has mode `0600`. Telemetry is disabled in the private Swamp profile. The CLI installation does not prove a scheduled service, a safe repair procedure, or an unattended firmware update. SRM recovery and an independent observer still need proof. The installed loving-kypris BIOS used the user's manual F7 selection, not an autonomous flash.

The checkpoint caller passes offline tests for stale receipts, changed bindings, old success results, partial backups, bounded copies, and restored artifacts. Its simulated full run requires restoration before cleanup. Two live runs passed on 2026-11-01. A direct run made snapshot `88b1a016`. A run through the Swamp service made `02562414`. Each run restored a byte-identical archive and passed all its archive checks. The Zerobyte API has no per-repository key scopes. The user approved a dedicated key without expiry and with organization-wide access. The user timer `mother-recovery-checkpoint.timer` runs the workflow at 00:30 UTC each day. `paphos-health-check` reports `mother-checkpoint-stale-Nh` or `mother-checkpoint-never` when the heartbeat from loving-kypris stops.

## Deploy Report and loving-kypris Liveness

`scripts/deploy-report.py` is plan step P8. The launchd agent `com.dktaohan.den-deploy-report` on M-02877 runs it at 08:15 each day. For paphos, oracle and M-02877 it reads the den commit in `/etc/den-revision` and the nixpkgs revision. `modules/deploy-revision.nix` writes that file with three lines: the flake revision, its narHash, and its lastModified time. paphos and oracle rebuild with `--override-input nixpkgs`, and Nix then drops `self.rev`. The report then finds the main commit whose commit time is lastModified, and confirms it by its narHash. The report asks GitHub how many commits of main the deployed commit lacks. It keeps one open issue with the label `deploy-report` for each failing step: `unreachable`, `upgrade-failed`, `den-revision-unknown`, `den-behind-main` (older than 36 hours), `nixpkgs-stale` (14 days) or `reboot-pending` (2 days). A later report that sees the step pass closes its issue. An unreachable host closes nothing. The issue shepherd of plan P7 must not close these issues. mahakala and pixel-fold record no den commit, so the report does not judge them.

`paphos-loving-kypris-liveness` samples loving-kypris every 2 minutes from paphos, as two targets: the host and Home Assistant. A target that fails for 10 minutes without a break sends one Telegram alert. The alert repeats every 2 hours while the target stays down. The first passing sample sends a recovery message. The check only reports and never power-cycles. It checks that Telegram accepts each message. A failed alert or recovery message is sent again at the next sample, and the unit fails until delivery succeeds. `paphos-loving-kypris-liveness-notify-test` sends one TEST message to prove the path. The firmware job on paphos now fails on every `fwupdmgr` exit code except 0 and 2 (nothing to do), and `paphos-health-check` reports `firmware-update-failed`.

## Runtime-state hygiene

`.swamp/` contains the generated Swamp extension catalog database, WAL, and
shared-memory files. It is local runtime state, not authored configuration, so
`.gitignore` excludes the whole directory. Keep `git status` limited to
intentional source changes; do not commit or delete this catalog as part of
publication.

## Guix containers and the Shepherd PID handshake

`guix/home-configuration.scm` declares Signet through `home-oci-service-type`.
It also started Headroom until 2026-12-01. That service runs `podman run --rm --replace` and then
waits for the container's PID, which Shepherd reads through
`make-forkexec-constructor … #:pid-file`. The generated entrypoint never passes
`--pidfile` to podman, so the wait depends on the daemon writing
`/run/<name>/<name>.pid` from inside the container — and Shepherd's default
`pid-file-timeout` is 5 s. Measured on 2026-11-27, twice in a row:

```
PID file '/run/signet/signet.pid' did not show up; terminating process 31410.
Service signet could not be started.
```

A start that times out that way is a *failed* start, and Shepherd does not retry
failed starts (`respawn?` applies only after a successful one), so the service
stays down until someone starts it. The signet container therefore passes
`--pidfile ~/.local/state/<name>.pid` through `extra-arguments` and points
`(pid-file …)` at the same path; podman writes the container's host PID within
milliseconds, before the daemon has to do anything. Verify with
`ls -l ~/.local/state/*.pid` and `herd status <name>`.

Signet is `(auto-start? #f)` since 2026-12-11 (bead `home-manager-4dei`).
Signet 1.0.1 holds about half a core while mahakala is idle. The second
`/app/bin/signet` process used 193 min of CPU in 6 h 06 min of uptime: about
53 % of one core on average, with top samples of 75-82 %. Nearly all of it ran
on the main thread, not in GC. We reported it upstream in
[Signet-AI/signetai#2311](https://github.com/Signet-AI/signetai/issues/2311).
The user Shepherd does not start Signet at login or after a Guix Home
reconfigure. `just deploy-mahakala-hm-only` still runs `herd enable signet`.
That only allows a manual start; it does not start the service.
To start Signet by hand, run `herd enable signet && herd start signet`.
`respawn? #t` stays, so a manual start still respawns after a crash. A
`guix home reconfigure` does not stop a Signet that runs. Stop it by hand with
`herd stop signet`. If Shepherd cannot stop it (on 2026-12-11 `herd stop` failed
with `In procedure setsid: Operation not permitted`), run `podman stop signet`.
While Signet is off, the local shim `~/.local/bin/signet` (not managed by this
repository) reads its input and exits 0 for `signet hook ...`, so the Claude
Code hooks stay quiet. All other shim commands fail fast. Turn `auto-start?` on again only after an image newer than
1.0.1 measures close to 0 % CPU while idle. The `container-updater` keeps
pulling `:latest`, so a manual start uses the newest image.

History: between 2026-11-12 and 2026-11-27 Signet was also `#f`, as a second
workaround, while the daemon was restarting in a ~2 s loop — 18 840
*successful* starts in `~/.local/state/shepherd/shepherd.log` — because a stale
PID 1 lock made the container exit immediately. `signet-lock-clean` fixes that at
the root. Auto-start went back on because the Claude Code session-start and
session-end hooks that call the `signet` shim failed for 15 days.

### Guix containers track :latest

Headroom (`gateway.json` `headroom.image`) on M-02877 and Signet
(`signet-image`) run `:latest` with no digest pin. Headroom also starts with
`--pull newer`, so any restart can move it. On mahakala the
`container-updater` home service checks once a day: an hourly loop runs the
check when `~/.local/state/container-updater.stamp` is older than 24 hours, so
suspend and reboots do not postpone it forever (a plain `sleep 86400` stops
counting while suspended). The first check waits 10 minutes after login.

For each entry it pulls the image (a failed pull is logged and retried next
run), restarts the service only if the container's image id differs **and** the
service is running — a stopped or disabled service stays that way — then runs
`podman image prune -f`. Before a signet restart it stops signet and copies
`~/.agents/data` to `~/.agents/data.bak-<old-image-id-12>-<YYYY-MM-DD>`,
keeping the three newest `data.bak-*` directories (by mtime, so a manual
backup with that prefix counts too). If the copy fails, signet is left stopped
rather than started on a new image without a backup. Signet 1.0 keeps its
database in `~/.agents/data/signet.db`; until 2026-12-24 the updater still
copied `~/.agents/memory`, which no longer existed, so it skipped every
snapshot without a word. Now a missing directory is logged and leaves signet
stopped, as a failed copy does.

The signet image is pinned to `v1.0.2-next.2670` until a stable release after
1.0.1 is on ghcr. 1.0.1 held 53-75% of one core while idle
(Signet-AI/signetai#2311, fixed upstream in 0a569238f); next.2670 measured
3-7% on the same data on 2026-12-24. From 1.0.2-next, local auth mode binds
only loopback (`"reason":"auth_mode_local"`), so the container runs with
`(network "host")` instead of publishing `127.0.0.1:3850:3850`.

The updater does not use `herd stop` or `herd restart`. On this machine they
fail for an OCI service with `In procedure setsid: Operation not permitted`
(guix issue [#12581](https://codeberg.org/guix/guix/issues/12581)).
`container-action` in `gnu/services/containers.scm` runs `exec-command` in
the shepherd process. The user shepherd is a session leader, so `setsid` fails.
The open fix is guix PR [#12601](https://codeberg.org/guix/guix/pulls/12601).
The updater runs `podman stop -t 30 <container>`, waits at most 30 s until
`herd status <service>` no longer shows `It is running`, takes the signet
snapshot, and then runs `herd start <service>`. If shepherd respawned the
service, `herd start` does nothing, and `podman run --replace` already uses the
new `:latest` image. Go back to `herd restart` when the pinned guix has the fix.

The same bug keeps an OCI service at "Replacement pending" after
`guix home reconfigure`, because shepherd cannot stop it. To apply the new
service definition by hand:

1. `podman stop <container>`
2. `herd unload root <service>` (this works when the service is stopped)
3. `herd eval root '(register-services (list (load "<new shepherd-<service>.scm>")))'`
4. `herd start <service>`

Tradeoff: there is no rollback by pin. To go back, stop the service, restore the
snapshot over `~/.agents/data`, and run the old image by id or tag
(`podman images` lists what prune has not removed yet). Large version jumps that
migrate `signet.db` — such as 0.214.x to 1.0 — should be done by hand once,
with a backup of `~/.agents`, before the updater takes over. Watch
`~/.local/state/container-updater.log`.

### Headroom cannot bind 8787 on mahakala while Caveman owns it

This section is history. mahakala does not run Headroom since 2026-12-01.

`gateway.json` publishes Headroom on `127.0.0.1:8787` for `mahakala`, but the
Caveman proxy owns that port on this host: `~/.caveman/run/8787.json` carries
`"owner":"wrap"`, and the listener is what `~/.pi/agent/models.json`,
`~/.codex/config.toml` and Claude's
`…/bili/http://127.0.0.1:8787/w/claude` chain all call. Headroom therefore fails
at start with:

```
Error: pasta failed with exit code 1:
Listen failed for HOST TCP port 127.0.0.1/8787: Address already in use
```

The container itself is healthy: `podman run … -p 127.0.0.1:8789:8787` served
`/health` and `/healthz` with 200 on 2026-11-27, so port ownership is the only
blocker. Moving Headroom to a spare port would create a second proxy that nothing
calls, so the port assignment is a human decision — either Caveman leaves 8787 or
`gateway.json` republishes Headroom elsewhere.

## Boot-time warnings this system no longer emits

`sh: vm.laptop_mode is deprecated. Ignoring setting.` came from TLP 1.9, not from
Guix's `%default-sysctl-settings`. `func.d/15-tlp-func-disk` writes
`/proc/sys/vm/laptop_mode` on every start, and `tlp-configuration` always writes
`DISK_IDLE_SECS_ON_*`. The kernel removed that knob, so every boot logged the
warning. `tlp-without-laptop-mode` in `guix/system.scm` skips that write.

`tlp-without-laptop-mode` also adds the `wrap-udev-helper` phase after `wrap`.
Upstream Guix `tlp` wraps `bin/` and `sbin/` but leaves `lib/udev/tlp-usb-udev`
unwrapped. Under eudev's minimal `PATH`, `85-tlp.rules` failed in `read_config`
(`id: command not found`, `mktemp: command not found`) and left USB devices at
`power/control=auto`. The `wrap-udev-helper` phase uses `wrap-program` with the
same `PATH` prefix as `wrap`, so `tlp-usb-udev` runs without Guile startup cost.
The `'webcam-0c45-no-autosuspend` service in `guix/system.scm` also installs
`80-webcam-0c45-no-autosuspend.rules` to force `power/control` to `on` for
`0c45:6723` at device probe.

To verify after a system deploy or USB replug:

- Check the sysfs attribute: `cat /sys/bus/usb/devices/1-5/power/control` (expect `on`).
- Check the udev helper under a minimal `PATH`:
  `env -i PATH=/bin:/usr/bin "$(dirname "$(dirname "$(readlink -f /etc/udev/rules.d/85-tlp.rules)")")/tlp-usb-udev" usb /devices/pci0000:00/0000:00:14.0/usb1/1-5`
  (expect zero `command not found` errors).

<!-- decapod:codebase-contract:start -->

## Codebase Contract Snapshot

- Operational/deployment/workflow surfaces (9): `.github/workflows/bump.yml`, `.github/workflows/dagger.yml`, `.github/workflows/decapod-validate.yml`, `.github/workflows/dependabot-spec-repair.yml`, `.github/workflows/eval-targets.yml`, `.github/workflows/retry-unacquired-runner.yml`, `.github/workflows/shepherd.yml`, `.github/workflows/tuwunel-update.yml`, `flake.nix`
<!-- decapod:codebase-contract:end -->

<!-- decapod:codebase-attestation:start -->

## Codebase Attestation

- Repository signal fingerprint: `77ba71f51c5557cbc5302bcc61647fe10fda3ff935afa9ad7237fb892463d203`
- Significant implementation surfaces: `.beads/` (1 files), `.dagger/` (12 files), `.github/` (8 files), `README.md/` (1 files), `docs/` (2 files), `modules/` (2 files), `scripts/` (22 files), `terraform/` (2 files)
- Refreshed from the current codebase by `decapod rpc --op specs.refresh`
<!-- decapod:codebase-attestation:end -->
