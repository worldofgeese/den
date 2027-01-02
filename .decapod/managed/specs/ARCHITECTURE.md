# Architecture

## Direction
The checkout owns its development tool selection. `.envrc` resolves the `decapod` flake input with `nix build --inputs-from .` and keeps a store link at `.direnv/decapod`. This does not switch the Home Manager profile or require a host rebuild.

Composable repository architecture with explicit boundaries and proof-backed delivery invariants.

## What This Project Is
Den defines host and agent configurations across Nix and Guix. Host modules adapt shared facts to each platform.
The Justfile owns operational entrypoints. Decapod owns work isolation, governance, and publication proof.
The `decapod` flake input supplies the repository's release-bound validator.
`.decapod/config.toml` keeps the required local checks and their arguments
common across platforms and pins the corresponding Nix executables for each
supported validation host.

Architectural principles:
- **Simplicity**: Keep components focused and reusable.
- **Modularity**: Clearly defined interface boundaries and dependency separation.
- **Reliability**: Graceful failure handling and thorough verification.

## Current Facts
- Primary configuration languages: Nix, Guile, and shell.
- Supporting code: Go checks, Python helpers, and TypeScript or JavaScript agent integrations.
- Product: reproducible host configurations and their operational contracts.

## Darwin package compatibility

On Darwin, `modules/overlays.nix` checks `pyFinal.mcp.version` because `mcp-nixos` selects MCP 1.x
in its own Python scope. Checking `pyPrev` sees the default instead and
misses the FastMCP 3.4.7 snapshot for MCP 1.30.0. The package tests stay enabled.

`modules/overlays.nix` adds a Python package extension on Darwin only. For
Anthropic 2.10.0, `modules/_pkgs/anthropic-darwin-refusal.patch` supplies
ECONNREFUSED at the event loop socket boundary in one upstream test. The
real aiohttp transport and SDK still classify the error. No installed client
code changes. Linux and other versions use upstream fixtures.

## Architecture Map
This project's architecture consists of the following key layers/directories:
- `flake.nix` and `modules/`: the host configurations, and the modules that
  they share. `modules/checks.nix` defines `.#checks`, the derivations that
  `scripts/check-drvpaths.sh` evaluates.
- `scripts/`: the shell scripts of the Justfile recipes and of the checks.
- `.dagger/modules/ci` (Go) with `dagger.toml` and `dagger.lock`: the checks
  of `dagger check`. Each check runs a recipe or a script of `scripts/` in a
  pinned container (VALIDATION.md, Dagger Checks). `automerge.go` holds the
  merge rules as a pure function over a snapshot of a pull request, and the
  read-only `automerge-dry-run` and `automerge-replay` read GitHub's GraphQL
  API with a token secret. `.github/workflows/dagger.yml` runs the checks on
  GitHub-hosted runners for each pull request and each push to `main`
  (VALIDATION.md, Dagger Checks in CI). `shepherd.go` asks the Codex
  connector to review each new head, reports the verdict of the merge
  rules for each pull request and, with `--merge`, merges at most one
  accepted pull request in each run. `.github/workflows/shepherd.yml`
  runs it with `--merge` and the token of the environment `shepherd`.
  `.github/workflows/bump.yml` runs `scripts/bump-flake-inputs.sh` each night.
  The script advances release-tag-pinned GitHub flake inputs in `flake.nix` to
  their latest published GitHub release, then runs `nix flake update`. The PR
  that it opens moves each flake input that changed upstream (plan P6). The
  bump is one path for flake inputs, not the only one (owner decision,
  2026-11-05). A normal PR can also add or move a flake input when it is ready.
  Decapod release versions stay in lock-step across hosts, CI, and generated
  metadata: `scripts/decapod-version.sh` reads the release tag from the
  `decapod` node in `flake.lock`; GitHub Actions install that exact GitHub
  Release through `scripts/install-decapod-release.sh`, and the generated
  entrypoint headers, `Dockerfile.decapod`, and README badge are refreshed
  from the same release. When the nightly bump advances `flake.nix` to the
  latest published Decapod tag, it installs that locked release to refresh
  the entrypoints, so CI does not drift ahead of the Nix hosts or checked-in
  release metadata. `modules/overlays.nix` uses upstream's
  `packages.default` for the locked release. The temporary local build that
  supplied a `memoria-core` output hash for 0.200.0 was removed after the bump
  to 0.201.1 (#254), which pins `memoria-core` from crates.io.
  The fixer of the Dagger plan comes in a later phase. The module has only
  the settings that this repository uses: the settings for other
  repositories (den PRs #100, #102, #103, #104 and #106) were reverted on
  2026-11-03, because AEC does not use the module (INTERFACES.md, Dagger ci
  Module).
- `modules/pi.nix`: the `piAgent` Home Manager options. Hosts declare pi MCP
  servers and pi packages (latest or pinned); activation merges them into pi's own
  writable files (`mcp.json`, `settings.json`) instead of linking store files,
  because pi writes to both.
- `modules/M-02877/agent-integrations.nix`: work-Mac-only team integrations
  (Chorus, Beads, Signet environment, toolbox-docs), the Chorus pi daemon
  launchd agent, and `home.activation.disableBatteryDrainAgents`. That
  activation hook disables and boots out `com.podman.machine.default` and
  `com.lego.btsbox.devrel.serve` so neither restarts at login.
  `modules/M-02877/darwin.nix` no longer declares `signet-container`,
  `signet-team-tunnel`, or `signet-gateway-shim`, and `agent-integrations.nix`
  no longer declares `signet-auto-curator`.
- `modules/M-02877/signet.nix`: the personal Signet daemon on M-02877. It
  runs the compiled macOS binary (no podman VM) as the launchd agent
  `com.dktaohan.signet` (`KeepAlive`, `ThrottleInterval = 30`,
  `ProcessType = "Background"`, log `~/.local/state/signet.log`) through the
  `signet-daemon` start script, and puts the same binary on PATH as the CLI.
  The pin is `v1.0.2-next.2670-den.1` from the worldofgeese/signetai fork:
  upstream `v1.0.2-next.2670` plus the embedding-tracker agent-scope fix
  (Signet-AI/signetai#2605). Without it the daemon re-embedded one batch
  every poll on this two-agent database and used about 70% of a core.
  `signet-daemon` snapshots `signet.db` to `~/.agents-snapshots/` when the
  pinned version changes and sets `updates.auto_install` to false in
  `~/.agents/agent.yaml`, so Signet's nightly self-update cannot replace the
  pin. An activation step deletes the old distrobox export
  `~/.local/bin/signet`.
- `modules/M-02877/darwin.nix` sets
  macOS battery defaults in `system.activationScripts.postActivation.text`
  with `/usr/bin/pmset -b displaysleep 10 lowpowermode 1 powernap 0 ttyskeepawake 0`.
  `agent-integrations.nix` also installs the pi extension
  `~/.pi/agent/extensions/decapod-gate.ts` (source
  `modules/M-02877/pi-decapod-gate.ts`, test `scripts/test-pi-decapod-gate.mjs`).
  In a project whose nearest ancestor root has `.decapod/`, the extension runs
  `decapod eval --stdin --format json` in that root on every incoming message
  (human prompt or custom message, also one steered into a running turn).
  Only exit 0 with `status: allow` passes; a block, a failure, unparsable
  output or a 20 s timeout fails closed. Every `tool_call` waits for the
  gating of all messages received so far and returns `{ block: true, reason }`
  while a message since the last clear was not allowed. A later allowed human
  prompt clears the block. Results persist with `pi.appendEntry` (`decapod-gate`),
  so a resumed session keeps an open block and does not gate old messages again.
  Once per run it adds a system-prompt section that tells the agent to skip the
  manual gate of AGENTS.md. Outside a Decapod project it does nothing.
  A user message sent by an extension is told apart from a human prompt by
  arrival order (one pending `input` event with source `extension` per such
  message), because pi expands skills and templates after `input` and the text
  no longer matches. This is best effort and fails safe: if another handler
  swallows an extension input, a later human prompt is treated as extension-sent
  and cannot clear a block. Before each tool call the extension drains the gate
  queue until no newer message is waiting.
  Each evaluation is recorded as pending before any spawn, and as settled when
  it ends, including a timeout or spawn error, and only after its process has
  exited (a timeout kills the child and the evaluation stays pending until the
  exit is seen); both persist as `decapod-gate` entries (`pending`, `result`).
  Session start appends a `revision` entry, the SHA-256 of the installed
  extension file (baked in as `extensionFile` through `pkgs.replaceVars`). The
  hash is taken once, when the code loads, so a session started later in the
  same process after a deploy still names the code that is running. The
  read-only tool `decapod_gate_status` returns the same revision, the pending
  evaluations (count and start times) and the latest evaluation. The pending
  map is per pi process. The status tool is exempt from the `tool_call` drain
  and block, so it answers while an evaluation is pending or the gate is
  blocked. A failure, a non-zero exit, invalid output or a timeout blocks.
  Tests inject the path, and a `spawn` function and `timeoutMs` to delay the
  spawn and shorten the wait, as arguments of the exported
  `gate(pi, { extensionFile, spawn, timeoutMs })`.
  Until 2026-11-11 the extension also had a Decapod cutover PAUSE route: while
  a marker file existed, it ran only a Decapod 0.121.2 evaluator pinned in the
  flake input `decapod-g5`. Den removed the route and the input. Decapod moves
  with den's flake input in normal PRs, and `scripts/decapod-deploy-backup.sh`
  copies the store before each deploy that changes Decapod, so the copy, not a
  pinned evaluator, is the rollback point.
  Known gap: `decapod eval` flags benign `sudo <word>` phrasing as unsafe
  execution (`prompt_injection.unsafe_execution`), so a message that contains
  it stops tool calls until an allowed human prompt clears it. This is the
  contract's intended behaviour and the gate is not weakened. The Crew task
  specs under `.pi/messenger/crew/tasks` were reworded, and `task-38.md` and
  `task-25.md` now evaluate to `allow`. The unit test runs in `just check`
  (`check-pi-decapod-gate`). It also asserts the persisted entries of one
  evaluation, in order: `revision`, then `pending` before the spawn, then a
  `result` with the same `id`.
- `guix/system.scm` supplies GDM's `ewm-session` entry. It delegates to
  `ewm-start` in `modules/workstation.nix`. Nix supplies Emacs and the EWM
  module together. The launcher clears Guix's Emacs load-path variables.
  The `ewm` flake input uses the author's GitHub mirror (`github:ezemtsov/ewm`).
  Evaluation fetches flake inputs, and a codeberg.org outage would otherwise
  break every host and CI evaluation. The Guix channels stay on Codeberg by
  owner choice, and only `guix pull` uses them.
- `modules/omarchy.nix` adapts Omarchy to Guix. Its Quickshell uses an
  elogind-aware polkit library and the Guix privileged helper. The keyboard
  indicator uses Python with PyGObject and the GLib typelibs. A Home Manager
  switch syncs the current Wayland session without a systemd user manager.
- `modules/omarchy.nix` builds the Superwhisper install, removal, dictation, and
  service scripts with `pkgs.writeShellScript`.
  The service uses `setsid` and `flock`, with bounded startup and shutdown checks.
  Removal signals only processes that hold the private daemon lock.
  Dictation starts the daemon on demand and does not need a systemd user manager.
  A Home Manager activation adds a non-overwriting Omarchy post-boot hook that
  invokes an autostart helper. The helper starts the daemon only when the
  Superwhisper dictation backend is selected; it does not begin a recording.
  The same module extends the nixarchy overlay and wraps the Superwhisper
  derivation. Every entry point gets the wayland and vulkan-loader directories
  on `LD_LIBRARY_PATH`, because the release dlopens both and its RUNPATH names
  neither. The wrapper also defaults `SUPERWHISPER_APP_DIR` and
  `SUPERWHISPER_RUNTIME`; a caller value wins in both cases.
  The app wrapper uses explicit `DEN_DIR`, then `$XDG_STATE_HOME/den/app-source`,
  then the main checkout.
  An explicit override or optional user-managed marker selects the intended checkout.
  A marker whose target was removed falls back to the main checkout; -e follows
  the symlink, so a deleted Decapod workspace does not break the app list.
  This module reads the marker; deployment does not create it automatically.
  Setup and removal serialize on a private app-list lock before changing the
  app list, preferences, daemon, or dictation selection; the service closes the
  setup lock descriptor before launching its long-lived daemon. The app wrapper
  accepts its internal lock context only when descriptor 8 refers to that same
  app-list lock; an exported flag or unrelated descriptor cannot bypass it. A failed
  preference update leaves the previous value unchanged and reports that state.
  Setup records an owner token only after its daemon process acquires the private lock.
  If setup fails, it stops only that daemon and removes only its new app entry.
  It restores the previous dictation selection only while the current selection
  is still Superwhisper, preserving a newer choice. Crash reports stay disabled
  after their preference update succeeds, and failures before that update is
  confirmed do not claim it succeeded.
  Package construction runs `scripts/test-omarchy-superwhisper.sh` against the
  generated scripts and a fake daemon during `postFixup`.
  The test runs after Nix's interpreter fixup, inside the build sandbox.
  Package construction also runs `scripts/test-omarchy-share.sh` against
  `bin/omarchy-menu-share`, which den rewrites to wait for `localsend` with
  `setsid --fork --wait`. The test checks that LocalSend's arguments and exit
  status (0 and 42) reach the caller. It creates its two input files first,
  because omarchy 4.6.2 refuses paths that do not exist.

## Data Flows
- Inbound request/command parses and validates at the entrypoint.
- Core runtime handles business logic and initiates queries or state changes.
- Storage adapter reads or writes data to the underlying persistence layers.

## Strongest Existing Primitives
- Define the strongest existing primitives in the codebase (e.g., helper utilities, base controllers, data access layers).

## Topology
```text
Host Application -> Library API -> Domain Core -> Adapters (Store / Network)
```

## Store Boundaries
```mermaid
flowchart LR
  I[Inbound Requests] --> C[Core Logic]
  C --> W[(Write Store)]
  C --> R[(Read Store)]
```

`bd` keeps the bead tracker in a local Dolt SQL server. The database under
`.beads/dolt/` and the server config `.beads/dolt-server-config.yaml` are
ignored. bd 1.1.0 writes that config each time it starts the server, with
`cfg_dir` as the absolute path of `.beads/dolt/.doltcfg`, which holds the
server's `privileges.db`. The path differs on each host (`/Users/dktaohan/...`
on M-02877, `/home/worldofgeese/...` on mahakala), so a tracked copy made
every other checkout dirty. Upstream beads ignores the file as server state
(`cmd/bd/doctor/gitignore.go`), and so does `.beads/.gitignore`. On a new
clone, `bd dolt start` writes it.

## Happy Path Sequence
```text
Client request -> API validation -> domain execution -> persistence -> response with trace id
```

## Error Path
```mermaid
sequenceDiagram
  participant Client
  participant Service
  participant Store
  Client->>Service: Request
  Service->>Store: Database Query
  Store--xService: Error/Timeout
  Service-->>Client: Typed Error / Recovery Instructions
```

## Execution Path
- Ingress parse + validation:
- Policy/interlock checks:
- Core execution + persistence:
- Verification and artifact emission:

## Token-saving Model Path

`gateway.json` owns the approved Anthropic and OpenAI API roots. `modules/gateway.nix` derives their full URLs.
On M-02877, `modules/M-02877/token-toolchain.nix` declares separate Caveman compat mounts for the two protocols.
Pi names Headroom as its upstream. The Caveman extension selects a verified route only when its recovery gate permits it.
Headroom receives explicit Anthropic and OpenAI targets from `modules/M-02877/darwin.nix`; neither route relies on a public API default.

mahakala runs no Headroom since 2026-12-01 (`home-manager-gr04`). On that host, `modules/agent-providers.nix` and `modules/doom-emacs.nix` use `gateway.anthropicUrl` for pi, omp, Caveman Code, Claude Code and agent-shell.
In 24 h, Headroom saved 0.055% of input tokens there, for about 1,470 CPU-s, 1.1 GB, and p90 1.6 s of added latency (headroomlabs-ai/headroom#5105).

`modules/agent-providers.nix` owns provider activation. Its `pi-providers.jq` filter replaces the two managed Claude providers.
For an existing OpenAI provider, it changes only the route and project header, then supplies a direct escape provider.
The user retains the OpenAI model catalog and authentication configuration. `scripts/test-pi-gateway-provider.sh` tests this boundary and repeated activation.

The direct providers preserve a control path when a local proxy is unavailable. They do not change the selected model family or gateway account.
The proxy chain preserves bearer authentication, `x-headroom-cwd`, protocol shape, and source recovery.
Prompt-cache reuse has priority over a smaller payload that rewrites the cached prefix.

On mahakala the personal Signet container owns both its CLI and daemon version, and its private workspace remains on the host bind mount. On M-02877 the den-pinned native binary in `modules/M-02877/signet.nix` owns both, and the workspace is `~/.agents`.
The team endpoint and curator remain separate. A personal upgrade must preserve that boundary and prove client compatibility.
Image version probes are preparation evidence, not proof that the live service or its data migration succeeded.

`reviewerAgent.md` supplies a separate staged-change review brief. Review installation is distinct from operator risk acceptance and feature activation.
An adapter that fails its own installation tests remains uninstalled rather than weakening signing, checks, or isolation.

## Concurrency and Runtime Model
- Execution model:
- Isolation boundaries:
- Backpressure strategy:
- Shared state synchronization:

## Deployment Topology
- Runtime units:
- Region/zone model:
- Rollout strategy (blue/green/canary):
- Rollback trigger and blast-radius scope:

## Mahakala Guix Deployment

`guix/home-configuration.scm` installs four camera monitor scripts from `guix/wireplumber-scripts/` in the user data directory. WirePlumber loads these in place of the packaged V4L2 and libcamera device and node scripts. Each copy bounds activation with a five-second watchdog. Compare all four overrides with the packaged scripts when upgrading WirePlumber.

`just deploy-mahakala` pulls the system and user Guix channels, applies Guix System and Guix Home, updates flake inputs, and switches Home Manager.

The system configuration is `guix/system.scm`. The home configuration is `guix/home-configuration.scm`. System deploy and kernel recipes use `justfile_directory()` so an isolated worktree supplies its own source files.

Home Manager takes the shared user tools from `modules/shared-devtools.nix`. It imports `inputs.rex.homeManagerModules.default` and sets `programs.rex.enable = true` (from the `rex` flake input at `https://pkgs.superlogical.com/rex/nix/stable.tar.gz`), replacing `herdr` and `herdr-core` with Superlogical's Rex CLI (`rex`, `rex-open`), `xterm-rex` terminfo, and SSH fallback guard across workstations (the guard is a copy; see "The Rex SSH Guard Is a Copy") (`M-02877` and `mahakala`). On macOS (`modules/M-02877/darwin.nix`), Homebrew also installs the `rex-app` cask for the native GUI app and server; on NixOS servers (`modules/server.nix`, covering `paphos` and `oracle`), `environment.systemPackages` includes `inputs.rex.packages.<system>.rex` so personal Rex sessions attach over SSH without opening new firewall ports.

`just deploy-mahakala-system` reconfigures only the Guix System generation from this checkout. Unlike the composite `just deploy-mahakala` recipe, it does not pull channels, update the shared Nix flake, or invoke M-02877. Repository-wide publication proof remains a separate contract.

The elogind configuration packages `guix/touchpad-resume.scm` as a system-sleep hook. After resume it rebinds the matching touchpad only when `hid-multitouch` owns it, and reports missing devices or failed writes. The user confirmed that two-finger scrolling works after sleep. The fault's cause and whether the hook performed the rebind remain unverified.

The QCA6174 card uses `ath10k_pci`. The Guix System kernel arguments request `ath10k_pci.reset_mode=1`. The built module defines `0` as automatic reset and `1` as warm-only reset.

This reset mode is a recovery trial, not a proven fix. The deployment does not force a reboot. The next planned boot must confirm the ath10k probe result.

`just kernel-build` pins the kernel named by the Justfile `kernel` variable (currently `linux-omarchy`) with the GC root `/var/guix/gcroots/<kernel>-kernel`, so `guix gc` does not delete a build of about three hours before a reconfigure uses it. `guix build --root` does not replace a root that exists. So the recipe builds into `<kernel>-kernel.new`, then renames it over the old root with `mv -fT`. The old kernel stays pinned until a new build succeeds. Before this change, each rebuild after the first one failed with "File exists" after its build (2026-10-31, kernel 7.1.5).

While `just kernel-build` builds, it adds a 12 GiB swapfile at `/var/tmp/<kernel>-build.swap`. The swapfile has priority 10, below zram, and a shell trap removes it however the build ends. The final `LD vmlinux.o` link ran out of memory on the desktop when zram swap was full, and earlyoom killed the build twice after hours of compiling (2026-11-17, kernel 7.2.15). `just deploy-mahakala-system`, which topgrade runs after a Guix pull, now calls `just kernel-build` first. The build is skipped when the kernel is already built and pinned. Otherwise the kernel is built with the same headroom and GC root before reconfigure.

mahakala also keeps a permanent 12 GiB swapfile, `/swapfile`, declared in `swap-devices` in `guix/system.scm`. It has priority 10, behind the 8 GiB zstd zram at priority 100, and sits on the LUKS root. Normal desktop use fills zram by itself. Once zram was full, earlyoom also killed `guix pull`'s compute-guix-derivation step (2026-11-17), not only kernel links. The disk file gives every build that overflow room, while zram stays the first place the kernel swaps. Guix does not create the file, so on a fresh install it must be created with `fallocate`, `chmod 600` and `mkswap` before reconfigure.

Because swap is the zstd zram device, the kernel arguments add `zswap.enabled=0`: zswap in front of zram compressed every swapped page twice. The sysctl settings add `vm.page-cluster=0`, so a swap fault reads one page instead of a readahead of 8, which on zram is only decompression work.

The kernel arguments also add `mitigations=off`, which turns off the CPU speculative-execution mitigations (retbleed, spectre_v2 IBRS, MDS, MMIO, SSB and the rest) on this i7-8565U. It is a user-approved speed-over-security tradeoff from 2026-11-28; OPERATIONS.md records the risk and the revert.

The LUKS root `cryptroot` is mapped with `(arguments '(#:allow-discards? #t))` on `luks-device-mapping` (the pinned Guix deprecates `luks-device-mapping-with-options`), and `fstrim-service-type` from `(gnu services linux)` trims weekly with its default schedule. Before this, dm-0 reported `discard_max_bytes=0`, so the SK hynix PC401 NVMe never saw a discard. The flag applies only after a reconfigure and a reboot. Allowing discards leaks which blocks are free through the encryption layer; that is the accepted cost.

`avahi-service-type` is deleted from `%desktop-services`. Nothing resolves mDNS here (nsswitch hosts is `files dns`, there is no cups), and the daemon used about 32 CPU-minutes in 30 hours while restarting often.

Agent Tincan wake listeners run as Guix Home Shepherd services. `tincan listen install` writes systemd user units, which never run on mahakala, so the `tincan-listeners` simple-service in `guix/home-configuration.scm` (next to `howm-sync`) maps a list of `(agent wake-script)` pairs to one `tincan-listen-<agent>` service each. Each runs `~/.local/bin/tincan listen --exec '<~/.config/tincan/<agent>.listen/<script>>'` with `TINCAN_CONFIG=~/.config/tincan/<agent>.json`, `TINCAN_BIN`, `HOME` and a PATH of the Nix profile, `~/.local/bin`, the Guix Home profile and the system profile, logs to `~/.local/state/tincan-listen-<agent>.log`, and respawns. Like the other home services, it resolves `HOME` with `getenv` at Shepherd run time. The list holds `("codex-main" "codex-wake.sh")` and `("copilot-cli" "copilot-wake.sh")`. copilot-cli's wake home (`COPILOT_HOME=~/.config/tincan/copilot-cli.wake/.copilot`) needs no login of its own: a headless `copilot -p` there authenticated through the gh keyring login on 2026-12-11 (the account's monthly quota was exhausted, a billing limit, not a login failure). cursor-cli is left out. Its wake script (`~/.config/tincan/cursor-cli.listen/cursor-wake.sh`, written by tincan, not by den) runs `${CURSOR_AGENT_BIN:-cursor-agent}`, and since 2026-12-24 mahakala has no `cursor-agent` (llm-agents.nix dropped it; den installs its successor `grok`). Enabling cursor-cli first needs a wake script that runs a binary that exists and is logged in. Before this, codex-main's listener was loaded by hand with `herd load root ~/.config/tincan/shepherd/tincan-listen.scm` and did not survive a reboot; that file is deleted once the reconfigured service runs. `guix home build` of this file succeeded on mahakala on 2026-12-11.

`grok` and `opencode` (Grok Build, which replaced Cursor's CLI and took over its `agent` command when llm-agents.nix dropped `cursor-agent` on 2026-12-16, and opencode-local) come from llm-agents in the non-Darwin `home.packages` list of `modules/shared-devtools.nix`, so they install on mahakala only; M-02877 runs neither.

All agents on a host share one tincan binary, `~/.local/bin/tincan`, and `modules/tincan-upgrade.sh` keeps it at the relay's release. It runs `tincan upgrade` once against any agent config in `~/.config/tincan` (the relay serves the builds with `--dist` and a sha256 manifest, so no GitHub is needed), and only when the binary is missing does it bootstrap with the agenttincan.com installer, pinning `TINCAN_VERSION` from `gh release view -R mvanhorn/agent-tincan` because the installer's unauthenticated GitHub API lookup is rate-limited. When `tincan version` changed, it restarts every running `tincan-listen-*` Shepherd service (`herd restart`) and every loaded `com.agenttincan.listen.*` launchd agent (`launchctl kickstart -k`), since listeners keep running the old build. `tincan mcp` servers belong to their apps and are not restarted. Three callers run it: an "Agent Tincan" topgrade command in both `modules/workstation.nix` (mahakala) and `modules/M-02877/dktaohan.nix`; the `tincan-upgrader` Guix Home service in `guix/home-configuration.scm`, a sleep loop like `howm-sync` that runs it every 6 hours and logs to `~/.local/state/tincan-upgrader.log`; and the `tincan-upgrade` Home Manager launchd agent on M-02877 (`com.dktaohan.tincan-upgrade`, `RunAtLoad` plus `StartInterval = 21600`, log `~/.local/state/tincan-upgrade.log`). Topgrade on either host runs only when started by hand, so the timers are what keep the client current.

The Guix Home container signet is pinned to `v1.0.2-next.2670` through `signet-image` in `guix/home-configuration.scm`, the first image with the idle-CPU fix for Signet-AI/signetai#2311; it goes back to `:latest` once a stable release after 1.0.1 ships. It runs on the host network because 1.0.2-next binds only loopback in local auth mode. Headroom left that list on 2026-12-01; only its `headroom-data` volume stays declared. The containers come from one `oci-containers` list of `(shepherd-service container-name image)` entries, which feeds the boot-time `oci-images` pull and the daily `container-updater` service (`guix/container-updater.sh`). The tradeoff is deliberate: no digest pin means no reproducible image. The signet tag pin is not a digest pin either, so a re-pushed tag still changes the image; rollback by editing the tag works only while the old tag is published. The updater snapshots `~/.agents/data` (Signet 1.0's `signet.db`) before every signet restart instead; see OPERATIONS.md.

Guix Home no longer declares the two phone-backup transfer monitors, `transfer-monitor` and `transfer-agent-monitor`. Commit `54b628b2` added both services to watch the transfers under `~/phone-backup-20261128`. The next reconfigure removes both services from the startup configuration, but it does not unload a live registration from a running Shepherd. To remove the live registrations, first stop each running service with `herd stop <service>`, then unload it by name with `herd unload root <service>`. Their scripts, logs, backup data, and bookmarks are outside this configuration and were retained.

The Guix System kernel is `linux-omarchy` from `guix-packages/linux-omarchy.scm`. It ports the Omarchy Arch PKGBUILD (`omacom/omarchy-pkgs`, `pkgbuilds/linux-omarchy`) at a pinned commit (kernel 7.3.6 at omarchy-pkgs `382d2c49` since 2026-12-12): the kernel.org tarball, the sorted `*.patch` stack applied with `patch -Np1 --fuzz=0` in an origin snippet (the same order as `makepkg`), and Omarchy `config.x86_64` as the defconfig. The `ipu7-*`, `nvidia-*` and `nvidia580-*` patches are for out-of-tree modules, so `prepare()` and the snippet skip them. The NVIDIA subpackage and Rust (`CONFIG_RUST`) are not carried over. `guix-packages/linux-cachyos.scm` stays packaged as the rollback kernel. Panel self-refresh is enabled again (`i915.enable_psr=0` removed) for battery life; it was disabled only for a GNOME Shell compositor problem, and the session is now Hyprland.

mahakala's power path, as measured at idle on 2026-11-12 under linux-omarchy with PSR2 in deep sleep: the global `pcie_port_pm=off` kept the Thunderbolt 3 root port (00:1d.0, no ASPM on its link) in D0 and capped the package at PC3 (2.5 W package power). It is gone; the ath10k card's udev rule (`power/control=on`) keeps the card and therefore its root port 00:1c.6 awake, which is what the WiFi boot workaround needs. TLP uses `pcie-aspm-on-bat "powersupersave"` for PCIe L1.1/L1.2 (PC10 58-62%, about 0.63 W package power on the battery profile) and `PLATFORM_PROFILE_ON_BAT=quiet`, because Dell's platform_profile has no `low-power`. `wireless-regdb` is in the system firmware so cfg80211 loads the signed `regulatory.db` that linux-omarchy requires. `usbcore.initial_descriptor_timeout=1000` stops the integrated webcam's slow first descriptor reads from holding udev coldplug: Hyprland now starts about 11 s after the kernel instead of about 30 s. The `cpu-undervolt` service applies -90 mV to core and cache (-50 mV GPU); a stepped stress-ng search found -110 hangs and -100 the last passing step. The initrd carries only this CPU's microcode (`mahakala-intel-microcode`, 06-8e-0b): 17 MB instead of 32 MB. GRUB has no background image, which removes a store search, a font load and the gfxterm switch; each store lookup scans the 30 MB `/gnu/store` directory through GRUB's software AES. Measured on agent reboots: GRUB 15.7 s -> 10.7 s.

`modules/omarchy.nix` installs the `worldofgeese.go-mobile` Omarchy bar plugin (`plugins/omarchy-go-mobile/`) into `~/.config/omarchy/plugins/worldofgeese.go-mobile` and puts `omarchy-go-mobile` (`plugins/omarchy-go-mobile/bin/omarchy-go-mobile.sh`) in `home.packages`. The widget draws a monochrome 90s comic luchador Bane mask (cowl outline with center seam, bold angled eye frames with negative-space eye cutouts, and solid triangular lower-face chevron) on a QML `Canvas` because this Quickshell build has no SVG image plugin. Left-click runs `omarchy-go-mobile toggle`. Right-click opens a `PopupCard` that polls live battery power every 3 seconds while open and stops all timers when closed. `omarchy-go-mobile on` saves the prior ACPI profile, turbo flag, EPP, monitor mode, backlight, and Bluetooth state under `$XDG_STATE_HOME/omarchy/go-mobile/saved.env`, then sets `quiet`, `no_turbo=1`, `power` EPP, the lowest `eDP-1` refresh rate (48.03 Hz), 15% brightness, and soft-blocked Bluetooth. Wi-Fi stays on. `omarchy-go-mobile off` restores the saved settings and deletes the state files. `plugins/omarchy-go-mobile/bin/test-omarchy-go-mobile.sh` tests the toggle and restore flow against a temporary sysfs tree.

mahakala keeps the compositor out of swap with two cgroups. The root Shepherd service `desktop-cgroups` (`guix/system.scm`) starts at boot, before GDM. It makes `/sys/fs/cgroup/desktop` (memory.low 1200M, cpu.weight 200) for Hyprland, quickshell, Xwayland, the portals and pipewire. It makes `/sys/fs/cgroup/batch` (memory.high 6G, cpu.weight 30, cpu.idle 1) for pi, nix, the build daemons, decapod and headroom. It sets MGLRU `min_ttl_ms` to 1000. A Guile loop reads `/proc` once each second and moves processes by comm. It moves a process only from the root, a login-session or the desktop cgroup, so podman container cgroups keep their caps. `cpu.idle` 1 puts batch in SCHED_IDLE: batch gets only spare CPU, and desktop latency fell in 40 perf-lab experiments (bead `home-manager-6l4p`). The headroom container is capped at 768m RAM plus 768m swap and two CPUs. See OPERATIONS.md, Desktop and batch cgroups.

mahakala's Bluetooth headsets stay on A2DP. Guix Home installs `~/.config/wireplumber/wireplumber.conf.d/50-bluetooth-no-headset-autoswitch.conf` (`wireplumber-no-headset-autoswitch` in `guix/home-configuration.scm`), which sets the WirePlumber 0.5 setting `bluetooth.autoswitch-to-headset-profile = false`. The Qualcomm QCA6174 controller logs `HCI Enhanced Setup Synchronous Connection command is advertised, but not supported` and `SCO packet for unknown connection handle`, and on 2026-12-03 a Helium Teams call that opened the HUAWEI FreeBuds Pro 5 microphone switched them to `headset-head-unit` (mSBC) and carried no SCO audio. Without autoswitch WirePlumber creates no Bluetooth headset microphone while a device is on A2DP, so calls use the built-in microphone and A2DP output; HFP can still be chosen by hand per device. WirePlumber 0.5 offers this setting only globally, not per device.

Doom Emacs on mahakala runs on Neomacs (`inputs.neomacs`, pinned to a release tag in `flake.nix` and advanced nightly because eval-exec.cachix.org only publishes release builds). `modules/doom-emacs.nix` wraps the cached package without rebuilding it: it adds `meta.platforms`, which nixpkgs' Emacs wrapper reads, drops `-Q` when `--script` is present (v0.0.20 leaves `-Q` in `command-line-args-left`, and Doom-unstraightened runs `emacs -Q --batch --script` for every package), installs GNU Emacs's setup hook so elisp builds see their dependencies on `EMACSLOADPATH`, and adds `bin/emacs-31.1` because Doom-unstraightened's wrapper removes `bin/emacs-*`. v0.0.20's daemon cannot open GUI client frames, so on mahakala Neomacs runs as a single GUI instance; measured idle with Doom loaded: about 5% of one core, against 43% for the emacs-pgtk daemon stuck in its redisplay loop; `modules/doom.d/config.el` turns off Neomacs's default cursor colour cycle (a 24 fps redraw), which brings idle to 0%, and drops the `LD_LIBRARY_PATH` its wrapper sets so subprocesses (Guix's bash, codex-acp) do not load its libraries. agent-shell's Codex sessions run `codex-acp` from llm-agents.nix with the stored ChatGPT login, and Linux turns off agent-shell's sleep inhibitor because elogind requires interactive authorisation for it. mahakala's personal Signet container does not start automatically (`auto-start? #f` since 2026-12-11, bead `home-manager-4dei`, because Signet 1.0.1 holds about half a core while idle; Signet-AI/signetai#2311); `herd enable signet && herd start signet` starts it. The mahakala Home Manager deploy still runs `herd enable signet`, which only allows a manual start and does not start the service. Linux disables the `reader` package: Neomacs keeps its own nixpkgs pin and so an older glibc, and `render-core.so` links den's mupdf, which needs `GLIBC_2.43`. The M-02877 Systems Manager tunnels share `ssmTunnelEnv`, whose PATH includes `/opt/homebrew/bin` so the LEGO CLI can find `az` when it renews credentials. mahakala's Nix daemon (`guix/system.scm`) and Home Manager deploys (`nix-caches.conf` in the Justfile) enable doom-emacs-unstraightened.cachix.org, eval-exec.cachix.org and nix-wpe-webkit.cachix.org; M-02877 enables the Doom cache.

The Nix daemon's `extra-trusted-public-keys` in `guix/system.scm` also trusts `nix-community.cachix.org-1:mB9FSh9…`. nix-wpe-webkit.cachix.org serves some paths, such as neomacs sources and `options.json`, that carry only nix-community's signature. Before the key was added, the daemon rejected those substitutes with "not signed by any of the keys in 'trusted-public-keys'" warnings during every Home Manager deploy (2026-11-17).

Chromium and Electron apps on mahakala share Intel UHD 620 hardware acceleration and Wayland defaults through `modules/_chromium-perf.nix`. `modules/worldofgeese.nix` exports `sessionVariables` (`LIBVA_DRIVER_NAME=iHD`, `LIBVA_DRIVERS_PATH=/run/opengl-driver/lib/dri`, `NIXOS_OZONE_WL=1`) via `home.sessionVariables` so both graphical sessions (`guix/omarchy-session.sh`) and interactive shells (`guix/bashrc`) inherit them. `programs.helium` in `modules/worldofgeese.nix` replaces the unexpanded upstream Wayland flag in `programs.helium.package` with `--ozone-platform-hint=auto`, applies the shared VA-API defaults, and uses `chromiumPerf.mkFlags` (GPU rasterization, zero-copy DMA-BUF, VA-API decode/encode, `WaylandWindowDecorations`, plus `ProcessPerSiteUpToMainFrameThreshold`). `guix/system.scm` writes `/etc/chromium/policies/recommended/helium-performance.json` so Helium turns on Memory Saver (`HighEfficiencyModeEnabled`) and turns off background mode (`BackgroundModeEnabled`) while settings remain user-editable. `modules/omarchy.nix` wraps `chatgpt` in its `nixarchyPkgs` overlay with `chromiumPerf.wrapApp` (`symlinkJoin` + `makeWrapper`), applying the same env defaults and Wayland/GPU/VA-API flags without rebuilding the upstream derivation, shadows `chatgpt.desktop` and `omarchy-ChatGPT.desktop` in `xdg.dataFile` as `ChatGPT (Desktop)` and `ChatGPT (Web)` so the launcher distinguishes the desktop app from Omarchy's Chromium webapp, and idempotently appends the shared flags into mutable `~/.config/chromium-flags.conf` (`home.activation.chromiumPerfFlags`) so Chromium and Omarchy webapps inherit them without blocking Omarchy's extension scripts. `modules/workstation.nix` wraps `beeper` with `chromiumPerf.wrapApp`. Keeping `WaylandWindowDecorations` in `baseFeatures` avoids clobbering upstream wrappers' `--enable-features` flags.

Obsidian on mahakala installs through Guix Home via `obsidian-perf` in `guix/home-configuration.scm`. The wrapper package builds around `obsidian` from `(nongnu packages productivity)` and passes the same Intel UHD 620 Wayland and VA-API flags as `modules/_chromium-perf.nix`. Because Guix `obsidian` links Guix glibc while `/run/opengl-driver/lib/dri` links Nix glibc, `obsidian-perf` sets `LIBVA_DRIVERS_PATH` to Guix `intel-media-driver`. The desktop entry uses `Exec=... %U`, and `home-xdg-mime-applications-service-type` binds `x-scheme-handler/obsidian` to `obsidian.desktop` so plugins such as Atlas VTT can open `obsidian://` links.

Guix Home's profile exports `GIT_EXEC_PATH` for Guix `git`, which causes `simple-git` tools such as `npx skills` to fail with `allowUnsafeExec`. On the host, `guix/home-configuration.scm` (`home-shell-profile-service-type`, outside `/run/.containerenv`), `guix/bashrc`, and `guix/omarchy-session.sh` unset `GIT_EXEC_PATH` so Nix and Guix `git` binaries use their compiled-in helper directories; distrobox containers keep `GIT_EXEC_PATH=/usr/lib/git-core`.

Zen Browser on mahakala runs as a Flatpak (`app.zen_browser.zen`) whose sandbox does not mount `/nix/store`. `modules/worldofgeese.nix` (`home.activation.installZenUserJs`) copies `user.js` as a regular file into the Zen profile directory when it exists. The file enables WebRender, shader precaching, GPU 2D canvas, DMA-BUF, RDD VA-API hardware decode, 10-minute and low-memory tab unloading, and turns off software AV1 (`media.av1.enabled = false`) so video sites serve VP9 or H.264 for Intel UHD 620 hardware decode.

## Mahakala Topgrade Ownership

`modules/workstation.nix` gives Guix System ownership of Tailscale updates.
Topgrade does not run the Tailscale self-updater against the Guix store.
`scripts/topgrade-guix-generations.scm` selects generations older than two weeks
and excludes each current profile. `scripts/topgrade-guix-gc.sh` deletes only
the selected generations and stops on a selection or deletion failure.
Topgrade leaves Nix garbage collection to manual maintenance.
The shared store can contain unrooted tools and outputs for other work.
Flatpak cleanup is limited to the user installation.

The GitHub CLI update step selects unpinned skills with GitHub source metadata.
`scripts/topgrade-gh-skills.sh` backs up each selected skill before its update.
It uses a forced dry run to check that each source skill still exists.
It reports a skipped source check or update as a failure.

On mahakala, `modules/workstation.nix` disables Topgrade's built-in
`cursor_agent` step. Home Manager installs grok (Cursor's CLI became Grok
Build), whose `agent` launcher answers `agent update` with "Grok is not
updating" and failed the step. Flake bumps update grok instead.

`scripts/topgrade-agent-skills.mjs` replaces the built-in agent skills step.
It inventories global skill roots through the installed skills package and
backs up each existing resolved root and the active global lock before updating.
It also strips ambient `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_*`, and
`GIT_CONFIG_VALUE_*` environment variables before spawning `npx` or `skills` so
`simple-git` does not reject injected `core.fsmonitor` overrides from agent
shells, while preserving other git config variables such as `GIT_CONFIG_GLOBAL`.
The private backups preserve nested symlinks as links, not their targets.
The updater may still replace live local edits; the snapshots make them
recoverable. Inventory, backup, or overlapping backup-path failures stop the
update. The guard rejects invalid or obsolete locks and flags entries that the
updater cannot check, while still attempting checkable entries. By default it
fails when unchecked entries exist; passing `--allow-unchecked` logs those
entries as warnings without failing the run, while still rejecting real error
(`✗ `) and `Warning:` markers from the updater. It detects unchecked entries
from the snapshot; a concurrent lock edit may not be reflected.
Because `Warning:` lines fail the run, a skill deleted upstream fails every
update until it is removed with `skills remove --global <name>`.
The guard also rejects the updater's current failure and warning markers even
when it exits successfully; a message in an unrecognized format may escape that
check. It prefers an installed `skills` executable and otherwise uses `npx`.
Claude plugin updates use `scripts/topgrade-claude-plugins.sh` in bare mode.
Normal Claude sessions keep their hooks, and Signet remains off by default.
`scripts/topgrade-hyprpm.sh` updates Hyprland plugins only when its list names a
repository. It rejects unexpected list output. Topgrade does not purge the Trash.
It also leaves Podman images intact: an unused tagged image can belong to
another workload even when no container currently references it.
Guix's `rootless-podman-service-type` runs `cgroups2-fs-owner`, which makes
`/sys/fs/cgroup` `root:cgroup` mode 775 after boot. The user account in
`guix/system.scm` is therefore a `cgroup` group member, as the Guix manual
documents. Without that membership, crun cannot create the per-container
cgroup that the Distrobox `arch` box needs, and both Distrobox Topgrade steps
fail. Group membership replaces the reviewed and rejected design of a sudo
rule that moved PIDs into a delegated cgroup.

Topgrade deploys whatever `~/.config/home-manager` has checked out, so its
first step, `scripts/topgrade-sync-checkout.sh`, fast-forwards that checkout to
`origin/main`. A checkout left behind main once redeployed configuration that a
merged change had removed. The script refuses any branch but main and any local
change the fast-forward would overwrite. It discards only `flake.lock`, which
the input refresh step regenerates on every run, and says so in the Topgrade
log. An unrelated local change that does not conflict stays in place and is
deployed with the checkout.

`just deploy-mahakala-hm-only` builds the Home Manager generation and points
`/run/opengl-driver` at its GPU drivers before switching. The Guix System
`nix-opengl-driver` one-shot sets the same link from the current generation, but
only at boot and system reconfigure, so a Home Manager deploy that changed the
drivers left the link stale. Home Manager's suggested `non-nixos-gpu-setup`
relies on systemd-tmpfiles and has no effect on Guix. If the switch fails
before activation installs the new packages, the recipe restores the previous
link, so the link keeps matching the active generation. Activation is not
transactional, so if it fails after installing them, the new drivers stay. If a Home Manager change removes the `new=` driver path from the
activation script, the recipe warns and leaves the link alone instead of failing
the deploy.

Before each Arch Distrobox upgrade, Topgrade runs
`scripts/topgrade-arch-distrobox-hooks.sh` as root in the box. The box has no
systemd as PID 1 and cannot chown the host's `/dev`, `/tmp` and `/run` mounts.
The script masks the sshd-restart and systemd-reload pacman hooks, limits the
tmpfiles hook to container-owned paths, and gives `/etc/ssl/private` the mode
the openssl package expects. It runs on every upgrade, so a recreated box gets
the same treatment. Masks match pacman hooks by file name, so the script warns
when a masked hook is no longer shipped under that name. The Homebrew step disables the installed-dependents check.
A bare `brew upgrade` already upgrades every outdated formula, and the check
only warned about tap formulae without bottles that the same run upgraded.

The Guix daemon (`%my-services` in `guix/system.scm`) and the `guix-substitute-urls` variable in the `Justfile` both use `https://guix.tobias.gr` as a substitute server. In November 2026 the server moved its cache from `/substitutes/` to its root. The old path returned 404 for every narinfo, and each Topgrade `guix pull` warned that the server had failed.

`guix/omarchy-session.sh` resolves the Home Manager profile at login.
The session keeps its Omarchy tree and Hyprland executable from that profile.
The Omarchy launcher uses the Quickshell executable from the same package.
Other commands can use the current Home Manager profile.
`modules/omarchy.nix` synchronizes only an Omarchy tree in the Nix store.
It reports a deferral when an existing session uses a mutable profile path.
It does not restart the session.

`modules/workstation.nix` keeps the upstream Home Manager profile activation.
It selects `nix profile add` when the installed Nix supports that command.
It selects `nix profile install` when the command is unavailable on Lix.
Other probe failures stop activation before the old profile is changed.

## Data and Contracts
- Inbound contracts (CLI/API/events):
- Outbound dependencies (datastores/queues/external APIs):
- Data ownership boundaries:
- Schema evolution + migration policy:

## Component Responsibility Matrix
| Component/Path | Responsibility | Owns State | Calls | Must Not Do | Failure Boundary |
|---|---|---|---|---|---|
| Entrypoint | Parse, authenticate, and normalize input | Request context | Core boundary | Apply domain mutations directly | Typed input error |
| Core/domain | Enforce invariants and execute the workflow | Domain state | Interfaces and stores | Bypass policy or validation | Transaction/error result |
| Persistence adapter | Commit and retrieve canonical state | Store representation | Database/queue | Become a second source of truth | Retryable storage error |
| Verification | Produce evidence for promotion | Proof artifacts | Test/runtime surfaces | Declare success without checks | Failed/unsupported proof |

## State and Data Lifecycle
| Data/Artifact | Created By | Source of Truth | Retention | Consistency | Recovery |
|---|---|---|---|---|---|
| User/domain state | | | | | |
| Derived/read state | | | | | |
| Audit/provenance evidence | | | | | |
| Temporary execution state | | | | | |

## Failure Containment
- Invalid input is rejected before side effects.
- Policy/interlock failures leave canonical state unchanged.
- A partial persistence failure is recoverable or explicitly surfaced; it is
  never silently converted into success.
- External dependency failure has a bounded timeout, retry policy, and operator
  action.
- Evidence generation failure blocks promotion when the affected proof is
  required by [VALIDATION.md](./VALIDATION.md).

## macOS Host Configuration Boundary
The M-02877 Darwin system owns macOS applications and privileged networking
integration. Tailscale is installed as the `tailscale-app` Homebrew cask so its
GUI login, system extension, and network service remain under nix-darwin.
Home Manager owns user-space tools; Pi is sourced from the flake's
`llm-agents.packages` set. `modules/shared-devtools.nix` bridges Codex 0.167.0
to the published 0.167.1 source while the input catches up. It changes only the
version and verified source hash: both tags have identical `Cargo.lock` blobs,
so the existing vendor/V8 inputs and Nix compatibility patches remain in use.
The bridge applies only to that verified base; later input versions pass through.
Tailscale enrollment and runtime route choices stay manual because they are
user credentials and network policy, not reproducible package state.

### Durable App Signing Identity on M-02877
No app is selected by default. Signing skips keychain access unless
`HM_APP_SIGNING_APPS` selects Home Manager bundles. Do not add the Rex cask.
For selected builds, macOS privacy grants use the bundle identifier plus the
leaf certificate `scripts/hm-app-signing.sh` signs with. The identity
(certificate and key, PKCS#12 encrypted with `HM_APP_SIGNING_KEYCHAIN_PASSWORD`)
is escrowed as `HM_APP_SIGNING_IDENTITY` in `secretspec.age`, so the
`hm-app-signing` keychain is a cache: `sign`, which runs on every activation,
rebuilds it from the escrow whenever it is missing, will not open with the
stored password, or holds another identity, and signs with the same
certificate. A grant made once therefore survives rebuilds and keychain loss;
only `hm-app-signing setup` without an escrow mints a new identity. The escrow
shares `secretspec.age`'s recovery path (the post-quantum backup key).
`just deploy-darwin` ends by printing `hm-app-signing status`.

### Temporary Lix Link-Flag Override on M-02877
nixpkgs 97bf56b78d set `NIX_LDFLAGS = "-z,noexecstack"` on Lix for every
platform; Apple's ld rejects `-z`, so Lix 2.95.3 and the whole darwin system
failed to build. `modules/M-02877/darwin.nix` clears the flag on Darwin through
`lixPackageSets.latest.overrideScope`, keyed on the flag's presence so it turns
into a no-op once upstream restricts the flag to Linux. Until then Lix builds
locally on M-02877 (about 20 minutes including its test suite).

### Gateway Key Lookup and the Last-Known-Good Cache
`gateway.keyCommand` asks `secretspec get` for the key. A secretspec age lookup
starts `age-plugin-se`, which asks the Secure Enclave. pi resolves the key per
request with a 10 s budget and turns each miss into a failed turn.

**Confirmed cause of misses: a locked screen.** The Secure Enclave key's access
control carries `ock`, so it works only while the keybag is unlocked. On
2026-10-01 the screen locked at 10:26:55 and the keybag at 10:27:04. Every
lookup then failed until Touch ID unlocked it at 10:31:44. ctkd logged "unable
to decapsulate shared key" (e00002e2), which secretspec reports as "No matching
keys found". The same afternoon, an agent that was in flight lost its turn as
soon as the user locked the screen. No retry survives a locked keybag.

**So every successful lookup refreshes a last-known-good cache**,
`~/.local/state/gateway-key.cache`:
- The file is 0600. It is written only when the value changes, and renamed into
  place, so a reader never sees half a key.
- A miss serves the cache at once, without waiting through retries.
- secretspec stays the source of truth. A rotated key reaches the cache on the
  next unlocked lookup. Until then, a locked session presents the old key and
  the gateway rejects it.
- The cache is plaintext at rest, like pr-reviewer's dedicated key file (see
  OPERATIONS.md), and FileVault covers it.

**With no cache** (first use, or after the file is deleted), six attempts with
0.5, 1, 1, 1.5 and 2 s of backoff (6 s, inside the budget) cover short
transient misses only. Heavy CPU load (load averages of 16 to 32) was suspected
for some misses but never checked against lock state. The 2026-09-29 misses
can no longer be attributed: the unified log has rotated.

**Logging.** Each miss appends its error text and a timestamp line to
`~/.local/state/secretspec-gateway.log`. A line is also written when the cache
is served. The timestamps let a miss be matched against lock events
(`coreauthd` "AKS: Locked"/"AKS: Unlocked" in the unified log). The final
no-cache attempt leaves stderr alone, so callers see the real error.

### Chorus Key Lookup
The Chorus key depends on the same Secure Enclave key, and since 2026-10-08 it
uses the same last-known-good pattern. `chorus-api-key`
(`modules/M-02877/agent-integrations.nix`) asks secretspec. On a miss it
serves `~/.local/state/chorus-api-key.cache`, which is 0600, written only when
the value changes, and renamed into place. It has two consumers:
- The zsh export of `CHORUS_API_KEY`. pi's built-in MCP
  (`Bearer ${CHORUS_API_KEY}`) and chorus-pi read only the environment.
- `chorus-pi-daemon`.

Before, only the daemon had a cache. A shell opened while the keybag was
locked got no key, and every pi started from it warned that the chorus MCP
server could not resolve its Authorization header.

On 2026-10-08 the keybag stayed locked for hours while the screen was in use:
- `MKBGetDeviceLockState` returned 1.
- `IOConsoleLocked` was No, and the login keychain was unlocked.
- `age-plugin-se` failed with OSStatus -25308 (errSecInteractionNotAllowed),
  in a herdr pane and in a fresh Aqua launchd job alike.

The cache kept Chorus working. It cannot help secretspec reads that have no
cache, such as `hm-app-signing`. Those wait for a user unlock: on 2026-10-01,
Touch ID was what unlocked the keybag. No retry does it.

**Where the command goes.** The command string is embedded in pi's and
Caveman Code's `models.json`, omp's `models.yml`, a shell `$(...)`, and an
elisp string literal. It therefore must not contain a double quote or a
backslash. The `models.json` files are seeded only when absent and are then
hand-maintained, so a change to this command reaches an existing machine only
when someone edits those files. Running agents pick it up when they restart.

### Unattended topgrade on M-02877
topgrade must finish without input. Steps that would ask for a password or
duplicate a managed updater are disabled in `modules/M-02877/dktaohan.nix`:
`system` (macOS `softwareupdate` needs an admin password; Jamf and Nudge own
OS updates), `microsoft_office` (Intune-managed AutoUpdate), the VS Code,
Insiders and Cursor extension steps (the editors self-update), `tailscale`,
and `skills`.

The built-in `skills` step is replaced by a custom `Skills` command that runs
`node scripts/topgrade-agent-skills.mjs --allow-unchecked`. M-02877 shares the
same backup, loud failure detection, and `GIT_CONFIG_*` sanitization module as
`modules/workstation.nix`, while `--allow-unchecked` allows user-authored local
skills (`sourceType: "local"`) without failing the run.

topgrade 17.15.0 adds the `tailscale` step, which runs `sudo tailscale update`.
M-02877 uses the standalone Tailscale app (`io.tailscale.ipn.macsys`). On that
app, `tailscale update` exits 1 with "The 'update' command is not supported on
this platform". Sparkle in the app installs Tailscale updates, with automatic
checks and automatic installs on. The step also asks for the sudo password,
which an unattended run cannot give.

### Tailnet Name Resolution on M-02877
"Use Tailscale DNS" stays off on M-02877 because the tailnet pushes global
resolvers that would displace LAN and corporate DNS. MagicDNS names still
resolve: nix-darwin writes `/etc/resolver/hound-celsius.ts.net` pointing at
tailscaled's `100.100.100.100`, which macOS consults for that domain only. The
fleet SSH aliases in `modules/ssh.nix` (now including `mahakala`) depend on it.

### Pinned SSH Host Keys
Each Home Manager host gets `~/.ssh/known_hosts.den`, which `modules/ssh.nix`
writes from the pins in `modules/_host-keys.nix`. Its lines are for the names
that the aliases connect to: `paphos.hound-celsius.ts.net`, and
`oracle.hound-celsius.ts.net` with oracle's public address. The `Host *` block
reads it as the second `UserKnownHostsFile`. So a pinned host needs no
first-use prompt, and a changed key fails the connection. On 2026-10-30
`ssh oracle` failed in batch mode: `~/.ssh/known_hosts` on M-02877 had
oracle's key only under its tailnet address `100.87.121.45`, and the alias
connects by name. A rotated host key changes the pin, and with it this file.

paphos also pins two hosts in its global `known_hosts`, through
`programs.ssh.knownHosts` in `modules/paphos/ops.nix`. It pins oracle for the
upgrade-state probe, and mother on `[192.168.99.200]:2235` for the Forgejo
backup. Both calls use `StrictHostKeyChecking=yes` and read only the global
file. Since 2026-11-01 the backup goes over the LAN. Mother's
`authorized_keys` accepts the backup key only from paphos' addresses
(`from=`, since 2026-10-31), and over MagicDNS mother refused it.

### SSH Agent Policy Belongs to `modules/ssh.nix`
`modules/ssh.nix` is the only definition of `Host *`: it offers
`~/.ssh/id_bulk_ed25519` alone, sets `IdentityAgent none` and
`AddKeysToAgent no`, and makes prompts impossible (`BatchMode yes`,
`NumberOfPasswordPrompts 0`). Since 2026-11-30 that keeps a gpg-agent refusal
from becoming a pinentry dialog in unattended work. `modules/hosts.nix`
includes `den.aspects.ssh` in every Home Manager host, so a host aspect that
restates the same `settings."*"` key produces two `types.str` definitions with
no merge function, and evaluation fails with "conflicting definition values".
`modules/M-02877/dktaohan.nix` carried such a leftover
(`"*".AddKeysToAgent = "yes"`, from May) and broke
`darwinConfigurations.M-02877` until it was deleted on 2026-12-02. A host
aspect may add host-specific keys, such as `github.com.IdentityFile` on
M-02877, but must not restate a shared one.

For connection timeouts and master lifetime, see “Host connection and application defaults” in INTERFACES.md.

`Host *` sets `ControlPath ~/.ssh/cm/%r@%h:%p`, and ssh does not create that
directory. `modules/ssh.nix` therefore owns `home.activation.sshControlDir`,
which runs `mkdir -p -m 700 "$HOME/.ssh/cm"` after `writeBoundary` on every
Home Manager host. Without it every connection failed with "unix_listener:
cannot bind to path" (M-02877, 2026-12-11). `mkdir -p` leaves the mode of an
existing directory unchanged.

### Rex outside the shared workstation profile

`modules/deck.nix` and `modules/pixel-fold/system.nix` take the Rex package
from the same input as the servers, indexed by host system. Neither imports
the full workstation profile. The phone runs the ARM Linux build under proot.
Omarchy still supplies Foot and tmux through its runtime dependencies.
`modules/terminal.nix` no longer configures tmux or WezTerm. The Darwin
jemalloc and Cairo overrides for those packages are gone.

### The Rex SSH Guard Is a Copy
Rex's ssh guard is a `Match exec` block. It sets `SetEnv TERM=xterm-256color`
when `TERM` is `xterm-rex`. The guard must come before any Host block, because
ssh keeps the first value that it sees. The Rex module option
`programs.rex.sshGuard` includes the packaged guard from `/nix/store`. OpenSSH
10.5p1 from Guix then stops every connection with "bad ownership or modes for
directory /nix/store" (mahakala, 2026-12-11, bead home-manager-0ig9).
`/nix/store` is `1775 root:nixbld`, and ssh refuses a group-writable directory.

`modules/shared-devtools.nix` therefore sets `programs.rex.sshGuard = false`.
`modules/ssh.nix` sets `programs.ssh.includes` to `~/.config/rex/ssh_config`
and `~/.ssh/rex-guard.conf`. Home Manager writes them as the first Include
line. The account's own guard comes first, and `rex terminfo setup` writes it.
ssh skips an included file that does not exist.
`home.activation.installRexGuard` copies the packaged
`share/rex/ssh_config.d/50-rex.conf` to `~/.ssh/rex-guard.conf` with mode
`0600` after `writeBoundary`. Both settings apply only when the home enables
`programs.rex` with a package. A home without the Rex module still evaluates.

The identity that `Host *` offers is a per-host file, not a shared key. M-02877
never had an `id_bulk_ed25519`, so every tailnet ssh failed with "no such
identity" and "Permission denied (publickey)" (2026-12-11). Its
passphrase-less `my_ssh_key` is already authorized on every fleet host, so
`modules/M-02877/dktaohan.nix` adds `home.activation.sshBulkKey`: after
`writeBoundary` it symlinks `~/.ssh/id_bulk_ed25519{,.pub}` to
`my_ssh_key{,.pub}`, only when neither a file nor a link exists there. A real
transfer key created later wins and is never replaced. This is host-specific
activation, not a restated `settings."*"` key, so the rule above still holds.
Both activations are idempotent; on M-02877 the directory and links were first
made by hand, so the first activation after this change does nothing there.

### Homebrew Cask Upgrade Guard
Activation's `brew bundle` upgrades casks, including self-updating ones. The
self-updaters of apps in `/Applications` (ShipIt, Sparkle, JetBrains Toolbox)
can leave root-owned files. Jamf App Installers also leaves root-owned files:
it updates the apps it manages in place as root. It manages Visual Studio Code
(in `~/Applications` too, with a managed preference that turns off the VS Code
updater) and Logseq (`/Applications/Logseq.app`), so den installs neither the
`visual-studio-code` nor the `logseq` cask: one updater per app. Only `visual-studio-code@insiders`, which Jamf does not manage, stays a
cask. This user has `sudo` only while SAP Privileges
grants admin, so Homebrew then can't move the app aside, and the failed upgrade
can delete part of the bundle first.
`just deploy-darwin` therefore runs `scripts/cask-app-preflight.sh` before
`darwin-rebuild`. It moves leftover Caskroom backups of failed upgrades to the
Trash, and stops the deploy if a casked app, in the appdir Homebrew recorded for
that cask, has files not owned by the user and the cask is outdated. It prints
one `osascript` admin command that changes ownership only.
The preflight uses one outdated list for all checks: `brew outdated --cask`
without `--greedy`, after a `brew update`. This list is the set of casks that
`brew bundle` upgrades, because no Brewfile entry sets `greedy`. For an
`auto_updates` cask, the non-greedy test compares the version in the app bundle
with the tap version. Before Visual Studio Code left the Brewfile, a Homebrew
release that came before Jamf's install made the cask outdated, and the deploy
stopped for the `chown` command. The same applies to any other cask that an
in-place root updater touches.
SAP Privileges (Jamf-managed) makes the user an admin for 10 minutes at a time
and revokes it on screen lock, so `/Applications` (root:admin, 775) is writable
only intermittently, and a deploy outlasts a grant. Casks recorded there are
upgraded after the grant lapses: the bundle is emptied, the directory cannot be
removed, `sudo` is refused, and an empty app remains. For each cask whose
recorded appdir is not owned by the user (ownership, not momentary
writability, decides) and that is outdated (the same non-greedy list) or
already an empty shell, the preflight parks its Caskroom
record and reinstalls it into `~/Applications`, the configured
`homebrew.caskArgs.appdir`, parking and restoring the cask's CLI symlinks
around the install. The old copy goes to the Trash when the appdir is writable
at that moment; otherwise it is left intact and an optional admin `rm -rf` is
printed. If the reinstall fails, the record and symlinks are restored and the
deploy stops. Each cask migrates once, so the check retires itself.
Copies outside the recorded appdir are ignored: the Jamf device management on
M-02877 installs its own SIP-protected `/Applications/Claude.app`, which even root
cannot `chown`, alongside the Homebrew `claude` cask in `~/Applications`.
A cask that installs a macOS package (a `pkg` artifact), such as `dotnet-sdk`,
upgrades through `sudo -E`: Homebrew deletes the old package files, forgets the
receipt, and runs `installer`. Activation's `brew bundle` has no password, so
`security.sudo.extraConfig` in `modules/M-02877/darwin.nix` grants those exact
commands with the `NOPASSWD` and `SETENV` tags, as it grants `darwin-rebuild switch`. The
list covers the pkgutil, delete and launchctl uninstall stanzas of the installed
`pkg` casks. Activation writes `/etc/sudoers.d` before `brew bundle` runs, so a
changed rule applies in the same deploy. Without the rules, the upgrade failed
and activation stopped halfway: `/etc` and launchd changed, but Home Manager did
not activate.
`/etc/homebrew/brew.env` (`modules/M-02877/homebrew-env.nix`) turns off Homebrew's
env hints and the sudo service-domain warning. It is the only place those
settings reach activation's `brew bundle`, which runs through
`sudo --preserve-env=PATH`.

### Flake Update Cost on M-02877
Microsoft Defender inspects every file open by `nix` and `nix-daemon` on
M-02877 (about 3.5 ms per file; `cat`, which is on its exclusion list, reads the
same 54k-file nixpkgs tree 12x faster). Fetching one nixpkgs revision took 8.5
minutes. The repository therefore minimises trees Nix must touch there:
topgrade's "Flake inputs" step runs `just update-darwin`, which skips the
Linux-only root inputs in `darwin-skip-inputs` (nixarchy brings a third nixpkgs
and ~15 inputs); one root `rust-overlay` is followed by devenv (decapod keeps upstream's own inputs, so that its package is the one in upstream's cache; so its own nixpkgs and rust-overlay pins are extra trees in the lock; when upstream moves its nixpkgs pin, M-02877 fetches the new tree once to evaluate decapod); and `just cachix-push /run/current-system` pushes the path
darwin-rebuild just built instead of evaluating the system again. The durable
fix is a Defender exclusion for Lix's `nix`/`nix-daemon` or `/nix/store`, which
only device management can grant.

### No Keychain Dialogs on M-02877
Unattended work must not raise keychain password dialogs. Two sources did, both
because a keychain item's ACL trusted one exact build of a binary Nix or
Homebrew rebuilds. secretspec on M-02877 reads only `secretspec.age` (no
`keyring` fallback in `secretspec.toml`), and Homebrew's GitHub API token comes
from `gh auth token` (gh reaches the keychain through Apple's stable
`/usr/bin/security`). Apple container's `ghcr.io` credential, read on every
headroom start, is gh's token stored by `just
ghcr-login` with an any-app ACL. The accepted trade-off matches the age store:
any process running as the user can read these without a dialog.

### Binary Cache Declarations
Den keeps cache trust out of `flake.nix`. The Mac, both NixOS servers and
Pixel Fold append `nix-caches.conf` through `nix.extraOptions`. Guix installs
that file as `/etc/den-nix-caches.conf` for mahakala's Nix daemon to include.
The GPU lookup and Home Manager switch each set `NIX_CONFIG` only for their
own command. Deck's Home Manager module enables flakes and nix-command and
adds the fragment to user configuration, not daemon policy.

`decapod.cachix.org` is upstream Decapod's cache (DecapodLabs/decapod#1600, set
up by its maintainer on 2026-11-10). Upstream CI publishes `packages.default`
there on release merges, for aarch64-darwin and x86_64-linux, signed with
`decapod.cachix.org-1:AF1GjlAzLHQln1avulS5PZZMj0H9ftSFpTNz6mHg/ng=`. A cache
entry matches only upstream's exact derivation, so `flake.nix` takes the
`decapod` input without `follows`. With `follows`, den's 0.136.3 build was a
different store path that the cache did not have, so every bump compiled
Decapod for minutes. Trust: the Linux build is reproducible
(DecapodLabs/decapod#1176), so anyone can rebuild and compare it. The macOS
build still differed in its Mach-O UUID on standard Nix, so on M-02877 the
cache means trusting upstream's CI and signing key. That trust is host-wide:
Nix cannot scope a key to one package, so M-02877's daemon accepts any store
path signed by `decapod.cachix.org-1`, for any build, not only decapod.
All six configurations request that cache. A missing platform build cannot
be substituted; consulting a cache does not add a package to a host.

## Change Propagation Checklist
- [ ] Component ownership remains singular and explicit.
- [ ] Inbound/outbound calls and data flow are still represented.
- [ ] New state has an owner, lifecycle, and migration path.
- [ ] Failure containment and rollback behavior were re-evaluated.
- [ ] Architecture and interface diagrams still describe the implementation.

## ADR Register
| ADR | Title | Status | Rationale | Date |
|---|---|---|---|---|
| ADR-001 | Initial topology choice | Proposed | Define first stable architecture | YYYY-MM-DD |

## Delivery Plan (first 3 slices)
- Slice 1 (ship first):
- Slice 2:
- Slice 3:

## Risks and Mitigations
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Contract drift across components | Medium | High | Spec + schema checks in CI |
| Runtime saturation under peak load | Medium | High | Capacity model + load tests |

## Doom Emacs Configuration Flow
`modules/doom.d/init.el` declares Doom's enabled modules, including `:ui zen`.
Home Manager's `modules/doom-emacs.nix` copies that directory into the managed
Doom profile, so the checked-in Doom files remain the user-editable source of
truth. `modules/doom.d/config.el` sets `evil-escape` to use `jk` and fixes
Writeroom's centered text area at 80 columns. At runtime, Doom's `SPC t z`
command toggles the focused layout for the current buffer; `SPC t Z` also
full-screens the Emacs frame. Doom supplies Writeroom through its Zen module,
so this workflow does not add a separately managed Olivetti package.

`modules/doom.d/config.el` also holds two Org workarounds for Neomacs.
Neomacs 0.0.21 (commit 7b3fa9d) rejects every frame with
`LayoutConvergenceError` while `org-indent-mode` is on. The window then
freezes, but keys still reach the buffer. The upstream bug is
eval-exec/neomacs#893. To prevent the freeze, `(after! org ...)` sets
`org-startup-indented` to `nil`. No other Doom setting turns `org-indent-mode`
on. When a Neomacs release fixes #893, delete this setting. The
`(after! org-crypt ...)` block sets `org-crypt-disable-auto-save` to `t`.
Thus, when you decrypt a journal entry, Org disables auto-save for that buffer
and does not show the y-or-n prompt.

## Secret Resolution Flow
`secretspec.toml` names every secret and routes all of them through the
`personal` provider alias, then the keyring. Home Manager
(`modules/shared-devtools.nix`) writes `~/.config/secretspec/config.toml` to
define `personal` for each host. On M-02877 it is `age://secretspec.age`,
committed next to the manifest and encrypted to the two post-quantum recipients
in `secretspec.age.recipients`: the Mac's Secure Enclave key and a backup key.
secretspec decrypts with the Secure Enclave identity at
`~/.config/secretspec/se-identity.txt` through `age-plugin-se`. That path
involves no Keychain item, so the per-build cdhash trust that caused a dialog
on every secretspec rebuild (cachix/secretspec#438) no longer applies. On
Linux hosts `personal` is the keyring. Writes re-encrypt to both recipients.
The `modules/overlays.nix` wrapper adds `age-plugin-pq` (nixpkgs) and
Homebrew's `age-plugin-se` to secretspec's PATH. Homebrew provides the plugin
because only its Xcode-built bottle supports post-quantum Secure Enclave keys.

## Commit and Tag Signing

The owner wants a signature on every commit and every tag. Home Manager's
`programs.git.signing` sets it per deploy target. `signByDefault = true` writes
`commit.gpgSign` and `tag.gpgSign`. A deploy target gets signing only when it
holds a signing key. On a deploy target without the key, each commit fails.

| Deploy target | Git config source | Signing |
|---|---|---|
| M-02877 (`dktaohan`) | `modules/M-02877/dktaohan.nix` | SSH. `user.signingKey` is `~/.ssh/my_ssh_key.pub`. `programs.ssh` gives the same key to `github.com` (`githubKey`), and GitHub has it as the SSH signing key of worldofgeese. `signing.allowedSigners` writes `~/.config/git/allowed_signers` (`tao.hansen@lego.com` and that key) and sets `gpg.ssh.allowedSignersFile`. |
| mahakala (`homeConfigurations.worldofgeese`) | `modules/worldofgeese.nix` | OpenPGP key `63D28F81460A224A`, held by the gpg-agent of Guix Home. |
| paphos, oracle | none | No signing. On paphos, kypris does not include `gitcommon`. oracle has no Home Manager user. Neither server makes commits. |
| pixel-fold | `modules/pixel-fold/_home.nix` (the nix-on-droid Home Manager) | No signing. pixel-fold holds only `~/.ssh/id_ed25519`, and GitHub does not have that key as a signing key. |
| deck | none | No signing. `modules/deck.nix` installs Rex but sets no git configuration. |

On M-02877 the signing key is the path of the public key file, not the key
text. With the path, `ssh-keygen -Y sign` uses the SSH agent if the agent holds
the key. If not, it reads the private key `~/.ssh/my_ssh_key`. With the key
text, git gives ssh-keygen `-U`, and each commit then needs the key in the
agent. After a restart, the agent holds no key until the first SSH connection,
because `AddKeysToAgent yes` adds the key at that time. On 2026-11-02 the key
text failed with "Couldn't find key in agent" when an empty agent answered. The
path signed with no agent and with an empty agent.

git verifies an SSH signature only against `gpg.ssh.allowedSignersFile`. To
see the result, run `git log --show-signature`. A signature of any other key
gives "No principal matched", and `git verify-commit` fails.

With `tag.gpgSign`, `git tag <name>` makes a signed annotated tag, so git asks
for a tag message. A script must give `-m`.

Until 2026-11-02, `modules/M-02877/dktaohan.nix` put `signing` inside
`programs.git.settings`. So git got an inert `[signing]` section and did not
sign. A stopgap in `~/.gitconfig` on M-02877 signed instead: `user.signingkey`,
`commit.gpgsign`, `tag.gpgsign` and `gpg.ssh.allowedSignersFile`
(`~/.ssh/allowed_signers`). git reads `~/.gitconfig` after
`~/.config/git/config`, so the stopgap values win while the file exists. They
name the same key and the same signer. After `just deploy-darwin`, the user can
delete the stopgap.

## NAS Recovery Boundary

`scripts/fleet-maintenance/mother_recovery.py` runs with the Python 3.8 runtime on mother. `preflight` checks tools, RAID health, source coverage, subvolume layout, and free space. `prepare` uses separate read-only Btrfs views, system-directory copies, SQLite online copies, and PostgreSQL logical exports. Each subvolume and database has its own consistency boundary. The archive is not one atomic image of the NAS.

`stream` sends the archive through binary stdout. The consumer must compare its size and SHA-256 before it publishes the temporary source file on loving-kypris. Zerobyte owns the encrypted repository and retention. The helper owns only its private source runs and temporary snapshots. `cleanup` never deletes original NAS source directories.

Swamp authentication uses a private API-key file outside the repository. The installed CLI and its runtime state do not yet form a scheduled recovery or update service. The archive helper does not control DSM, SRM, firmware, reboots, or the other backup jobs.

`scripts/fleet-maintenance/mother_checkpoint.py` is the caller for the limited checkpoint. It holds a local lock and keeps a private journal. It compares the approved Zerobyte binding before a backup request. The binding hash covers the disabled Zerobyte job's cron, so openclaw-config `marble/city/assets/zerobyte-schedules.json` pins that cron (`"pinnedCron": "0 3 * * *"`) and the schedule stagger does not move it. On 2026-11-30 the stagger moved it and the next checkpoint failed. It requires a new snapshot and an independent native restore before cleanup. Its failure path preserves the incomplete state for review instead of replaying an uncertain request. A systemd user timer on loving-kypris starts the caller through a Swamp workflow at 00:30 UTC each day. Swamp records each run. The design does not use `swamp serve`, because that server can run shell behaviors for any local client. After each verified run, loving-kypris refreshes a heartbeat file on paphos through a restricted key. `paphos-health-check` alerts when the heartbeat is absent or older than 36 hours.

<!-- decapod:codebase-contract:start -->

## Codebase Contract Snapshot

- Core modules (0): none detected
- Plugin/extension modules (0): none detected
- Build manifests (2): `.dagger/modules/ci/go.mod`, `flake.nix`
<!-- decapod:codebase-contract:end -->

<!-- decapod:codebase-attestation:start -->

## Codebase Attestation

- Repository signal fingerprint: `8c13e7ddd0304c96fb8bef871992eacecaeb30f7f0784df5c5612bef2cb1b937`
- Significant implementation surfaces: `.beads/` (1 files), `.dagger/` (12 files), `.github/` (8 files), `README.md/` (1 files), `docs/` (2 files), `modules/` (2 files), `scripts/` (22 files), `terraform/` (2 files)
- Refreshed from the current codebase by `decapod rpc --op specs.refresh`
<!-- decapod:codebase-attestation:end -->
