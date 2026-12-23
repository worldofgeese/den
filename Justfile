# Den mono-repo deploy recipes

# Explicit Guix substituters (matches guix/system.scm + official defaults).
# Passing --substitute-urls overrides daemon config until reconfigure applies new settings.
guix-substitute-urls := "https://substitutes.nonguix.org https://cache-cdn.guix.moe https://guix.tobias.gr https://bordeaux.guix.gnu.org https://ci.guix.gnu.org"

# Guix System kernel: package (and module) name under guix-packages/.
kernel := "linux-omarchy"
# GC root for the built kernel. Keeps a kernel alive between
# `just kernel-build` and the `guix system reconfigure` that adopts it.
kernel-gc-root := "/var/guix/gcroots/" + kernel + "-kernel"
repo-dir := justfile_directory()
tofu-r2 := repo-dir + "/scripts/tofu-r2.sh"

# Closure `just cachix-push` uploads by default. Cache entries are per system,
# so each host pushes its own: mahakala the Home Manager activation package,
# M-02877 the nix-darwin system.
default-cachix-attr := if os() == "macos" { ".#darwinConfigurations.M-02877.system" } else { ".#homeConfigurations.worldofgeese.activationPackage" }

default:
    @just --list

# Deploy everything on mahakala (Guix System + Guix Home + Home Manager)
deploy-mahakala:
    just deploy-mahakala-system-full
    just guix-pull-home
    just deploy-mahakala-guix-only
    just update
    just deploy-mahakala-hm-only

# Deploy only Home Manager on mahakala (refreshes flake inputs first)
deploy-mahakala-hm:
    just update
    just deploy-mahakala-hm-only

# Switch Home Manager against the CURRENT flake.lock -- no input refresh.
# Split from deploy-mahakala-hm so an unattended runner can treat the input
# refresh and the switch as independently-failing steps: a forge outage during
# `just update` then leaves the already-locked closure deployable.

# Switch Home Manager without touching flake.lock, then push the result.
#
# Wired here rather than in deploy-mahakala or deploy-mahakala-hm because both
# route through this recipe, so one line covers all three callers. Cache entries
# are per system and this recipe runs ON mahakala, so default-cachix-attr takes
# its non-macOS branch and uploads the Home Manager activation package rather
# than M-02877's darwin closure. Non-fatal for the same reason as deploy-darwin,
# and note the push needs CACHIX_AUTH_TOKEN in mahakala's own secretspec
# provider -- until it is set there, this warns on every deploy and uploads
# nothing.
# The Omarchy session needs the nixarchy and Hyprland caches (and numtide for
# llm-agents). Measured 2026-09-19 against the omarchy package alone: with them,
# 3 derivations built and 19 MiB fetched; without, 16 derivations (ttfx compiled
# from source) and 346 MiB. They used to come from flake.nix's nixConfig via
# accept-flake-config; they are declared here instead, pinned to their keys, so
# no other host sees them and no future input can add a substituter. worldofgeese
# is a trusted user in guix/system.scm, so the daemon honours them.
# decapod.cachix.org is upstream Decapod's cache (DecapodLabs/decapod#1600); it
# serves the decapod package of shared-devtools, because flake.nix takes that
# input without `follows`. Its Linux build is reproducible (decapod#1176).
mahakala-hm-caches := "https://cache.numtide.com https://nixarchy.cachix.org https://hyprland.cachix.org https://decapod.cachix.org https://doom-emacs-unstraightened.cachix.org https://eval-exec.cachix.org https://nix-wpe-webkit.cachix.org"
mahakala-hm-keys := "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g= nixarchy.cachix.org-1:05JOuIlsQOWY2/5DQMq7JEA1hwlhgvmMWowMfka8mMM= hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIITemDosxrE9/Kb+PfYvE= decapod.cachix.org-1:AF1GjlAzLHQln1avulS5PZZMj0H9ftSFpTNz6mHg/ng= doom-emacs-unstraightened.cachix.org-1:O5oOlRPnmQEvVaFyuMTmthCEooHbrg54WgSLR07tmg4= eval-exec.cachix.org-1:xvopUI7X7+Vt1gaSsWJ0PQFPP66vs8v5iIaz6boxf64= nix-wpe-webkit.cachix.org-1:ItCjHkz1Y5QcwqI9cTGNWHzcox4EqcXqKvOygxpwYHE="
deploy-mahakala-hm-only:
    #!/usr/bin/env bash
    set -euo pipefail
    old_drivers=$(readlink /run/opengl-driver || true)
    gen=$(just _mahakala-gpu-link)
    if ! NIX_CONFIG="$(printf 'warn-dirty = false\nfallback = true\nextra-substituters = %s\nextra-trusted-public-keys = %s' '{{ mahakala-hm-caches }}' '{{ mahakala-hm-keys }}')" home-manager switch --flake "{{ repo-dir }}#worldofgeese"; then
      # Activation is not transactional: once it has installed the new
      # packages, they need the new drivers. Otherwise the old ones come back.
      if grep -qsF "$(readlink -f "$gen/home-path")" "$(readlink -f ~/.nix-profile)"/manifest.*; then
        echo "warning: activation failed after installing packages; kept the new GPU drivers" >&2
      elif [ -n "$old_drivers" ] && [ "$(readlink /run/opengl-driver || true)" != "$old_drivers" ]; then
        sudo ln -sfT "$old_drivers" /run/opengl-driver
      fi
      exit 1
    fi
    update-desktop-database ~/.local/share/applications
    # A switch replaces the shepherd service definitions, so shepherd reports
    # "Replacement pending (restart to upgrade)" and any service that stops after
    # that can no longer be started: it comes back `disabled`, and `herd start`
    # fails with "Service X is currently disabled". Re-enable the long-lived
    # daemons here so a deploy never leaves one unstartable. Bit us on
    # 2026-11-28: signet sat stopped until `herd enable signet` was run by hand.
    for svc in signet; do
      herd enable "$svc" >/dev/null 2>&1 || true
    done
    just cachix-push || echo "warning: cachix push failed; cache is stale but the deploy succeeded" >&2

# Point /run/opengl-driver at the GPU drivers of the generation about to be
# activated. guix/system.scm's nix-opengl-driver one-shot does the same from
# the *current* generation, but only at boot and system reconfigure, which
# Topgrade runs before Home Manager. Whenever a deploy changed the drivers, the
# link went stale and activation's checkExistingGpuDrivers warned "GPU drivers
# require an update". Home Manager's suggested non-nixos-gpu-setup is the
# systemd-tmpfiles route, which does nothing on Guix. The build is the one
# `home-manager switch` would do next, so the switch reuses it. Prints the
# generation's path.
_mahakala-gpu-link:
    #!/usr/bin/env bash
    set -euo pipefail
    gen=$(NIX_CONFIG="$(printf 'warn-dirty = false\nfallback = true\nextra-substituters = %s\nextra-trusted-public-keys = %s' '{{ mahakala-hm-caches }}' '{{ mahakala-hm-keys }}')" \
      nix build --no-link --print-out-paths "{{ repo-dir }}#homeConfigurations.worldofgeese.activationPackage")
    # The new= line is Home Manager's internal; if it changes, keep the deploy.
    drivers=$(grep -m1 -oP '(?<=^new=)\S+' "$gen/activate" || true)
    if [ ! -d "$drivers" ]; then
      echo "warning: no GPU driver path in $gen/activate; /run/opengl-driver left as is" >&2
    elif [ "$(readlink /run/opengl-driver || true)" != "$drivers" ]; then
      sudo ln -sfT "$drivers" /run/opengl-driver
    fi
    echo "$gen"

# Reboot mahakala to its desktop with no passphrase (guix/agent-unlock.sh).
# The session comes up locked; release it with `just mahakala-session-unlock`.
mahakala-agent-reboot:
    /run/privileged/bin/sudo /run/current-system/profile/bin/agent-unlock reboot

# Release the lock an agent-unlock boot starts with. Any other lock is denied.
mahakala-session-unlock:
    XDG_RUNTIME_DIR="/run/user/$(id -u)" WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-1}" \
      OMARCHY_PATH="$HOME/.local/state/nix/profiles/home-manager/home-path/share/omarchy" \
      "$HOME/.local/state/nix/profiles/home-manager/home-path/bin/omarchy-shell" lock unlock

# Deploy only Guix Home on mahakala (pulls user channels first)
deploy-mahakala-guix:
    just guix-pull-home
    just deploy-mahakala-guix-only

# Pull the user's Guix channels. Uses the repo channels.scm and the same
# substituters as every other recipe; a bare `guix pull` inherited neither.

# Pull the user's Guix channels only (no reconfigure)
guix-pull-home:
    guix pull --substitute-urls="{{ guix-substitute-urls }}" -C "{{ repo-dir }}/guix/channels.scm"

# Reconfigure Guix Home against the user's CURRENT channels (no pull).
# Telegram's C++ build exhausts 16 GiB at the daemon's four-core default,
# so serialize Home builds when no substitute is available.
deploy-mahakala-guix-only:
    guix home reconfigure --substitute-urls="{{ guix-substitute-urls }}" --cores=1 "{{ repo-dir }}/guix/home-configuration.scm"

# Split out from reconfigure because a pull can bump nonguix's kernel base config
# (e.g. 7.0-x86_64.conf -> 7.1-x86_64.conf), which changes the
# kernel derivation hash and silently orphans an already-built
# kernel. Pull deliberately, then check, then reconfigure.

# Pull root's Guix channels only (no reconfigure)
guix-pull-system:
    sudo bash -c 'source /root/.config/guix/current/etc/profile && guix pull --substitute-urls="{{ guix-substitute-urls }}" -C "{{ repo-dir }}/guix/channels.scm"'

# No pull: reconfigures against root's CURRENT channels. `just kernel-build`
# runs first: it returns in seconds when the kernel is built and pinned, and
# otherwise builds it (~3h on 4 cores) with swap headroom and a GC root.

# Reconfigure Guix System against root's current channels (requires sudo)
deploy-mahakala-system:
    just kernel-build
    sudo bash -c 'source /root/.config/guix/current/etc/profile && guix system reconfigure --substitute-urls="{{ guix-substitute-urls }}" --fallback -L "{{ repo-dir }}/guix-packages" "{{ repo-dir }}/guix/system.scm"'

# The occasional "I accept a multi-hour kernel build" path.

# Full enchilada: pull channels, build kernel, then reconfigure Guix System
deploy-mahakala-system-full:
    just guix-pull-system
    just deploy-mahakala-system

# Evaluates with root's guix on purpose: your user profile is usually a different
# generation and resolves a DIFFERENT derivation, so a user-side build is wasted.

# Report whether the kernel root's Guix wants is already built
kernel-status:
    #!/usr/bin/env bash
    set -euo pipefail
    # -n as well as -d: a bare `guix build -d` blocks on the build lock whenever a
    # kernel build is already running, and a status probe must never hang.
    # -n prints prose rather than a bare path, so scrape the .drv out of it.
    drv=$(sudo bash -c 'source /root/.config/guix/current/etc/profile && guix build -n -d -L "{{ repo-dir }}/guix-packages" -e "(@ ({{ kernel }}) {{ kernel }})"' 2>&1 \
        | grep -ao '/gnu/store/[a-z0-9]\{32\}-{{ kernel }}-[0-9.]*\.drv' | head -1)
    if [[ -z "$drv" || ! -e "$drv" ]]; then
        echo "kernel-status: could not evaluate kernel derivation" >&2
        exit 1
    fi
    out=$(grep -ao '/gnu/store/[a-z0-9]\{32\}-{{ kernel }}-[0-9.]*' "$drv" | head -1)
    echo "derivation: $drv"
    echo "output:     $out"
    if [[ -n "$out" && -e "$out" ]]; then
        echo "status:     BUILT (reconfigure will reuse it)"
    else
        echo "status:     NOT BUILT (reconfigure would build it inline, ~3h)"
    fi
    # -e, not just readlink: readlink -f on a missing path echoes the path back,
    # which would misreport "stale" when no root has ever been created.
    if [[ -L {{ kernel-gc-root }} ]] && root=$(readlink -f {{ kernel-gc-root }}) && [[ -e "$root" ]]; then
        if [[ "$root" == "$out" ]]; then
            echo "gc-root:    pinned (survives guix gc)"
        else
            echo "gc-root:    STALE, points at $root"
        fi
    else
        echo "gc-root:    none (a built kernel is GC-eligible immediately)"
    fi
    echo "running:    $(uname -r)"
    echo "system gen: $(sudo guix system describe 2>/dev/null | sed -n 's/^  label: //p' | head -1)"

# Registers a GC root at {{kernel-gc-root}}. Without one, a freshly built kernel
# has zero referrers and `guix gc` (which topgrade runs) deletes it before any
# reconfigure can adopt it -- burning a ~3h build every single time.
# Safe to re-run: if it is already built this returns in seconds.

# Build the kernel root's Guix wants and pin it against GC
kernel-build:
    #!/usr/bin/env bash
    set -euo pipefail
    status="$(just kernel-status)"
    if grep -Fq 'status:     BUILT (reconfigure will reuse it)' <<<"$status" \
        && grep -Fq 'gc-root:    pinned (survives guix gc)' <<<"$status"; then
        echo "kernel-build: current kernel is already built and pinned; skipping"
        exit 0
    fi
    log="/tmp/{{ kernel }}-build-$(date +%Y%m%d-%H%M%S).log"
    echo "kernel-build: logging to $log"
    echo "kernel-build: follow with  tail -f $log"
    # `guix build --root` does not replace a root that exists ("File exists"),
    # so each rebuild after the first one failed after its build. Build into a
    # new root, then rename it over the old one: the old kernel stays pinned
    # until a new build succeeds, and rename(2) replaces the link in one step.
    # -T stops mv from moving the new link into the store directory that the
    # old link points to. The rm removes a new root that an interrupted run
    # left; the old root stays.
    sudo rm -f {{ kernel-gc-root }}.new
    # The final `LD vmlinux.o` link needs more memory than zram swap leaves
    # free on a busy desktop, and earlyoom then kills the build after hours of
    # compiling. A temporary disk swapfile below zram's priority gives the link
    # headroom; the trap removes it however the build ends.
    swap=/var/tmp/{{ kernel }}-build.swap
    cleanup_swap() { sudo swapoff "$swap" 2>/dev/null || true; sudo rm -f "$swap"; }
    trap cleanup_swap EXIT
    cleanup_swap
    sudo fallocate -l 12G "$swap"
    sudo chmod 600 "$swap"
    sudo mkswap -q "$swap"
    sudo swapon --priority 10 "$swap"
    sudo bash -c 'source /root/.config/guix/current/etc/profile && guix build --substitute-urls="{{ guix-substitute-urls }}" --fallback --root={{ kernel-gc-root }}.new -L "{{ repo-dir }}/guix-packages" -e "(@ ({{ kernel }}) {{ kernel }})"' >"$log" 2>&1
    sudo mv -fT {{ kernel-gc-root }}.new {{ kernel-gc-root }}
    echo "kernel-build: done -> $(readlink -f {{ kernel-gc-root }})"

# Deploy NixOS on paphos (remote server; build on target by default)
deploy-paphos host="paphos" build-host="paphos" user="kypris":
    just update
    NIX_CONFIG='warn-dirty = false' nix run nixpkgs#nixos-rebuild -- switch --flake .#paphos --target-host {{ user }}@{{ host }} --build-host {{ user }}@{{ build-host }} --use-remote-sudo

# Deploy Paphos against current flake.lock without refreshing inputs.
deploy-paphos-locked host="paphos" build-host="paphos" user="kypris":
    NIX_CONFIG='warn-dirty = false' nix run nixpkgs#nixos-rebuild -- switch --flake .#paphos --target-host {{ user }}@{{ host }} --build-host {{ user }}@{{ build-host }} --use-remote-sudo

# Deploy NixOS on oracle (Oracle Cloud aarch64; build on target by default).
# The address comes from oracle.json, the same file modules/oracle/facts.nix reads,
# so the deploy default and the tailscale relay endpoint cannot disagree. Override
# for a one-off: just deploy-oracle host=nixos@NEW_IP build-host=nixos@NEW_IP
deploy-oracle host="" build-host="":
    #!/usr/bin/env bash
    set -euo pipefail
    default="$(python3 -c 'import json; f = json.load(open("oracle.json")); print(f["deployUser"] + "@" + f["publicIp"])')"
    target="{{ host }}"
    build="{{ build-host }}"
    [[ -n "$target" ]] || target="$default"
    [[ -n "$build" ]] || build="$default"
    NIX_CONFIG='warn-dirty = false' nix run nixpkgs#nixos-rebuild -- switch --flake .#oracle --target-host "$target" --build-host "$build" --use-remote-sudo

# Deliberately does NOT run `just update`: coupling deploy to a 15-input flake
# update means any single forge outage (codeberg 503, github stall) blocks a
# deploy whose closure is already locked. topgrade runs `just update` as its
# own step, so input refreshes still happen — they just fail independently.
#
# Deploy nix-darwin on M-02877 (macOS)
# `--option warn-dirty false`, not `env NIX_CONFIG=...`: the sudoers rule in
# modules/M-02877/darwin.nix whitelists `darwin-rebuild switch *`, and wrapping
# it in env makes /usr/bin/env the command sudo matches, which is denied.
# Pushes what it just activated, so the cache is populated by deploying rather
# than by remembering. Measured 2026-09-19: this closure contains
# emacs-with-packages, the doom chain and decapod's Rust build -- 25 source
# derivations, 10m35s -- none of which were cached, because the push was a
# manual target nobody ran. The push is non-fatal on purpose: a failed upload
# means a slow next deploy, not a broken this one.
#
# The push has so far failed only while the Mac was locked (2026-11-09; a bad
# token or a network outage would fail it too). The Secure Enclave
# age key that decrypts CACHIX_AUTH_TOKEN (age-plugin-se, access control none)
# still needs an unlocked Mac. Both failures on 2026-11-06 (13:11 and 14:38 CET)
# ran with the display off since 13:07:29 (pmset log). A background push from a
# detached worktree with the Mac unlocked works ("Nothing to push - all store
# paths are already on Cachix"). The next deploy made while the Mac is unlocked
# uploads the whole closure, so the cache recovers by itself. Hence the warning.
#
# cask-app-preflight runs first: activation's `brew bundle` upgrades casks, and
# an upgrade over an app with root-owned files, or in an appdir this non-admin
# user cannot write, fails and can leave the app half-deleted or empty. It
# moves such casks to ~/Applications first. See scripts/cask-app-preflight.sh.
#
# decapod-deploy-backup runs just before darwin-rebuild: when the deploy
# changes the decapod package, it copies the shared store
# .decapod/data/decapod.db to ~/.local/state/den-decapod-backups first, because
# a new Decapod can migrate that store at its first command. See
# scripts/decapod-deploy-backup.sh.
#
# deploy-freshness runs before all of them: a checkout that does not contain
# origin/main removes merged work from the machine. See
# scripts/deploy-freshness.sh.
#
# One lock, /tmp/den-darwin-switch.lock (macOS /usr/bin/lockf), is held from the
# start of cask-app-preflight through the end of darwin-rebuild switch, so two
# deploys cannot overlap. A second deploy fails at once (`-t 0`; lockf exits 75)
# with a line that points at `pgrep -fl 'darwin-rebuild switch'`. The lock covers
# only those three steps (cask-app-preflight, decapod-deploy-backup and
# darwin-rebuild): the freshness check and the cachix push stay outside it.
# `sh -c` runs sudo as its direct command, so `darwin-rebuild switch *` in the
# sudoers rule still matches (see the env note above).
deploy-darwin:
    ./scripts/deploy-freshness.sh
    /usr/bin/lockf -k -t 0 /tmp/den-darwin-switch.lock sh -ec './scripts/cask-app-preflight.sh; ./scripts/decapod-deploy-backup.sh; sudo -H /run/current-system/sw/bin/darwin-rebuild switch --option warn-dirty false --fallback --flake .#M-02877' || { rc=$?; [ "$rc" -ne 75 ] || echo "error: another switch is running (lock /tmp/den-darwin-switch.lock); pgrep -fl 'darwin-rebuild switch' shows it" >&2; exit "$rc"; }
    @just cachix-push /run/current-system || echo "warning: cachix push failed, most likely because the Mac is locked (the Secure Enclave key that decrypts the Cachix token works only while it is unlocked); the switch succeeded, and the next deploy made while the Mac is unlocked pushes the whole closure" >&2
    @# Surface the signing state every deploy: a broken signing keychain once
    @# went unnoticed for hours as one warning line inside topgrade output.
    @hm-app-signing status || true

# Deploy nix-on-droid on pixel-fold (Android/Termux)
deploy-pixel-fold:
    just update
    NIX_CONFIG="$(printf 'warn-dirty = false\nfallback = true')" nix-on-droid switch --flake .#pixel-fold

# Force every registry-derived entity's check, without known-noise custom-output
# warnings. Coverage is defined in modules/checks.nix, so adding a host or home
# to modules/hosts.nix extends this gate with no edit here.
#
# Forces drvPaths rather than running `nix flake check`: the checks for the four
# non-darwin entities cannot be BUILT here, only evaluated, and evaluating them is
# what catches the regression class. `nix flake check` remains valid on a machine
# that can build them.
#
# Runs scripts/check-drvpaths.sh instead of one blanket `nix eval`: some darwin
# checks trigger an import-from-derivation (IFD) build that this host cannot
# perform without a remote aarch64-darwin builder, and that failure is a
# daemon-level build error that a single `nix eval` call cannot isolate. The
# script forces each check's drvPath separately, skips only the specific
# missing-builder failure with a clear warning, and still hard-fails on any
# other evaluation or build error.
#
# Depends on install-hooks so a fresh clone arms the pre-commit gate the first
# time it runs the gate manually, instead of relying on someone remembering.
check: install-hooks
    ./scripts/check-drvpaths.sh
    if [[ "$(uname -s)" == Darwin ]]; then just check-doom-darwin; fi
    just check-guix
    just check-fmt
    just check-shellcheck
    just check-decapod-overrides
    just check-pi-decapod-gate
    just check-pi-gateway-provider
    just check-headroom-storage
    just check-container-updater
    just check-decapod-deploy-backup
    just check-bump-flake-inputs
    just check-topgrade

# Prove the project overrides in .decapod/OVERRIDE.md are actually loaded.
#
# Decapod applies an override only from the four-backtick source block of a
# current generated directive section. Prose written under the same heading but
# outside that block is inert: it reads like policy, it validates, and Decapod
# never loads a byte of it. This repository sat in exactly that state - every
# override written, none applied - and nothing reported it, because an unapplied
# override is indistinguishable from an empty one without asking the binary.
#
# `context.resolve` is the only honest source: it returns a resolved_authority
# entry per applied override. Zero means the file is decorative again.
# The Dagger check ci:decapod-overrides runs the same script.
check-decapod-overrides:
    ./scripts/check-decapod-overrides.sh

# Unit tests for the pi extension that runs the Decapod prompt gate
# (modules/M-02877/pi-decapod-gate.ts). The test imports the .ts file directly,
# which needs Node with built-in type stripping (22.18 or newer); nixpkgs' node
# has it.
check-pi-decapod-gate:
    nix run --inputs-from . nixpkgs#nodejs -- --test scripts/test-pi-decapod-gate.mjs

# Keep user authentication and model data intact when Pi routes change.
check-pi-gateway-provider:
    nix shell --inputs-from . nixpkgs#bash nixpkgs#jq --command bash scripts/test-pi-gateway-provider.sh

# Exercise the rendered startup guard without touching live containers.
check-headroom-storage:
    nix shell --inputs-from . nixpkgs#python3 nixpkgs#jq nixpkgs#perl --command python3 scripts/test-headroom-storage.py

# Run the Guix container updater against stub podman/herd; touches nothing live.
check-container-updater:
    bash scripts/test-container-updater.sh

check-bump-flake-inputs:
    nix shell --inputs-from . nixpkgs#bash nixpkgs#python3 --command python3 -B -m unittest scripts/test_bump_flake_inputs.py

check-topgrade:
    nix shell --inputs-from . nixpkgs#bash nixpkgs#coreutils nixpkgs#python3 nixpkgs#jq nixpkgs#nodejs --command python3 -B -m unittest discover -s scripts -p 'test_topgrade_*.py'

# Tests for the store copy that `just deploy-darwin` makes when a deploy
# changes Decapod (scripts/decapod-deploy-backup.sh). Stub `nix` and `sqlite3`
# commands stand in for the evaluation and the store. The second run checks that
# the test ignores an inherited GIT_DIR, which a git hook exports: the test once
# re-initialized den's repository as bare from the pre-commit hook
# (home-manager-i133). The recipe clears the hook's git variables first, so its
# own `git init` of the decoy cannot do the same.
check-decapod-deploy-backup:
    #!/usr/bin/env bash
    set -euo pipefail
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX \
      GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
    ./scripts/test-decapod-deploy-backup.sh
    # The hook of a commit from a linked worktree exports that worktree's gitdir
    # (.git/worktrees/<name>); `git init` under it marks the main repository bare.
    test="$PWD/scripts/test-decapod-deploy-backup.sh"
    decoy="$(mktemp -d)"
    trap 'rm -rf -- "$decoy"' EXIT
    git init -q "$decoy/main"
    git -C "$decoy/main" -c user.name=decoy -c user.email=decoy@example.invalid \
      -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m decoy
    git -C "$decoy/main" -c core.hooksPath=/dev/null worktree add -q "$decoy/wt"
    (cd "$decoy/wt" && GIT_DIR="$(git rev-parse --absolute-git-dir)" "$test")
    if [ "$(git --git-dir="$decoy/main/.git" config --get core.bare)" != false ]; then
      echo "test-decapod-deploy-backup.sh changed the repository in GIT_DIR (core.bare)" >&2
      exit 1
    fi

# Regenerate the Decapod entrypoint projections after a Decapod upgrade.
# `decapod init with --force` resets `external_tracker` and `[tracker] provider`
# in .decapod/config.toml on every run, so the recipe puts the current file back,
# also when init fails. It deletes the `.bak` copies of the old projections; git
# keeps them.
decapod-refresh:
    #!/usr/bin/env bash
    set -euo pipefail
    keep="$(mktemp)"
    cp .decapod/config.toml "$keep"
    trap 'cp "$keep" .decapod/config.toml; rm -f "$keep"' EXIT
    decapod init with --all --force --no-specs --no-ci
    rm -f AGENTS.md.bak CLAUDE.md.bak GEMINI.md.bak CODEX.md.bak

# Syntax- and load-check the Guix modules. Skips cleanly where guix is absent:
# it only exists on mahakala, and a check that fails on darwin for a missing
# interpreter is worse than no check. Loading each file evaluates the record it
# defines (operating-system, home-environment, package), so this catches the
# unbound-variable and bad-field class without building anything.
check-guix:
    #!/usr/bin/env bash
    set -euo pipefail
    # The PULLED guix, not whichever one PATH happens to offer.
    #
    # system.scm uses (nongnu packages linux) and (rosenthal services
    # networking), which only a guix whose channels include nonguix and
    # rosenthal can resolve. /run/current-system/profile/bin/guix knows only the
    # channels the running system was built with, so under a session that puts
    # the system profile first -- as the Omarchy session did until it was fixed
    # to prepend ~/.config/guix/current/bin -- this check failed with "no code
    # for module (nongnu packages linux)" on a config that builds perfectly
    # well, which reads as a broken repository rather than a shadowed binary.
    guix_bin=guix
    if [ -x "$HOME/.config/guix/current/bin/guix" ]; then
        guix_bin="$HOME/.config/guix/current/bin/guix"
    elif ! command -v guix >/dev/null 2>&1; then
        echo "check-guix: guix not found, skipping"
        exit 0
    fi
    for scm in guix/system.scm guix/home-configuration.scm guix-packages/linux-cachyos.scm guix-packages/linux-omarchy.scm; do
        echo "check-guix: loading $scm"
        "$guix_bin" repl -L guix-packages "$scm" >/dev/null
    done
    "$guix_bin" repl scripts/test-touchpad-resume.scm

# Everything `just check` covers, plus the checks that need extra tooling or
# provider state and so must stay out of the pre-commit path.
check-all: check
    just check-oracle-image
    just oracle-tofu-fmt-check
    just oracle-tofu-validate
    just tuwunel-tofu-fmt-check
    just tuwunel-tofu-validate

# Build Darwin Doom wrapper and verify generated CLI and GUI launchers
check-doom-darwin:
    #!/usr/bin/env bash
    set -euo pipefail
    wrapper=$(nix build --no-link --print-out-paths --impure --expr '
      let
        flake = builtins.getFlake (toString ./.);
        packages = flake.darwinConfigurations.M-02877.config.home-manager.users.dktaohan.home.packages;
      in
        builtins.head (builtins.filter
          (package: flake.inputs.nixpkgs.lib.getName package == "doom-emacs-wrapped")
          packages)')
    test -x "$wrapper/bin/emacs"
    test -x "$wrapper/bin/emacsclient"
    test -x "$wrapper/Applications/Doom Emacs.app/Contents/MacOS/Doom Emacs"
    test -f "$wrapper/Applications/Doom Emacs.app/Contents/Resources/DoomEmacs.icns"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$wrapper/Applications/Doom Emacs.app/Contents/Info.plist")" == DoomEmacs ]]
    [[ "$(<"$wrapper/bin/emacs")" == *'/Users/dktaohan/Applications/Emacs.app/Contents/MacOS/Emacs'* ]]
    [[ "$(<"$wrapper/bin/emacsclient")" == *'/Users/dktaohan/Applications/Emacs.app/Contents/MacOS/bin/emacsclient'* ]]
    [[ "$(<"$wrapper/bin/emacs")" == *'DOOMPROFILE="nix"'* ]]
    [[ "$(<"$wrapper/bin/emacs")" == *'DOOMLOCALDIR="/Users/dktaohan/.local/share/nix-doom"'* ]]
    [[ "$(<"$wrapper/bin/emacs")" == *'libemutls_w.a'* ]]
    [[ "$(<"$wrapper/bin/emacs")" == *'/opt/homebrew/bin'* ]]
    [[ "$(<"$wrapper/bin/emacs")" == *'/etc/profiles/per-user/dktaohan/bin'* ]]
    package_names=$(nix eval --no-warn-dirty --json .#darwinConfigurations.M-02877.config.home-manager.users.dktaohan.home.packages \
      --apply 'ps: map (p: p.pname or p.name) ps')
    [[ "$package_names" == *'"omp"'* ]]
    # agent-providers.nix replaces agents.claude-code with this wrapper (same
    # bin/claude, gateway env baked in); two packages cannot both ship bin/claude.
    [[ "$package_names" == *'"claude-code-gateway"'* ]]
    [[ "$package_names" == *'"claude-agent-acp"'* ]]
    [[ "$package_names" == *'"copilot-cli"'* ]]
    echo "Darwin Doom launchers validated: $wrapper"

# Build worldofgeese Doom under amd64 Linux emulation and validate agent wiring
# through emacsclient. Reuses a named Nix volume across runs.
check-doom-linux-image:
    #!/usr/bin/env bash
    set -euo pipefail
    podman run --rm --arch amd64 --privileged --security-opt label=disable \
      -v doom-linux-nix:/nix -v "{{ justfile_directory() }}:/work:ro" -w /work \
      docker.io/nixos/nix:2.31.2 sh -lc '
        set -euo pipefail
        git config --global --add safe.directory /work
        export NIX_CONFIG="extra-experimental-features = nix-command flakes
        sandbox = false
        filter-syscalls = false
        max-jobs = 2
        cores = 2"
        wrapper=$(nix build --no-link --print-out-paths --impure --expr '\''
          let
            flake = builtins.getFlake (toString /work);
            packages = flake.homeConfigurations.worldofgeese.config.home.packages;
          in
            builtins.head (builtins.filter
              (package: flake.inputs.nixpkgs.lib.getName package == "doom-emacs-wrapped")
              packages)'\'')
        socket=doom-linux-image-test
        cleanup() {
          "$wrapper/bin/emacsclient" --socket-name="$socket" --eval "(kill-emacs)" >/dev/null 2>&1 || true
        }
        trap cleanup EXIT
        "$wrapper/bin/emacs" --daemon="$socket"
        "$wrapper/bin/emacsclient" --socket-name="$socket" --eval '\''
          (progn
            (require (quote agent-shell))
            (require (quote agent-shell-anthropic))
            (require (quote agent-shell-github))
            (let ((mcp-names
                   (lambda ()
                     (mapcar (lambda (server) (alist-get (quote name) server))
                             agent-shell-mcp-servers))))
              (unless (and
                       (fboundp (quote agent-shell-anthropic-start-claude-code))
                       (fboundp (quote agent-shell-github-start-copilot))
                       (fboundp (quote agent-shell-omp-start))
                       (equal agent-shell-github-acp-command (quote ("copilot" "--acp")))
                       (equal agent-shell-omp-acp-command (quote ("omp" "acp")))
                       (equal (funcall mcp-names) (quote ("nixos")))
                       (progn
                         (lego-agent-shell-toggle-mcp)
                         (equal (funcall mcp-names) (quote ("nixos" "emacs" "emcp"))))
                       (eq lego-agent-shell-emcp-profile (quote inspect)))
                (error "agent-shell image validation failed: copilot=%S omp=%S mcp=%S profile=%S"
                       agent-shell-github-acp-command agent-shell-omp-acp-command
                       (funcall mcp-names) lego-agent-shell-emcp-profile))
              (format "agent-shell image validation passed: Claude Code, Copilot, OMP; opt-in MCP %S"
                      (funcall mcp-names))))'\''
      '

# Update all flake inputs
# Lix 2.95 can hang forever after the last tarball finishes streaming: the
# socket stays ESTABLISHED with no bytes, so stalled-download-timeout never
# fires. On 2026-09-24 this stalled a topgrade run for 45 minutes. SIGKILL,
# not SIGTERM: on SIGTERM Lix writes whatever it has locked so far, leaving a
# partial flake.lock; SIGKILL leaves the old lock intact. A healthy update
# takes one to two minutes, so fifteen is a hang, not a slow network.
update:
    timeout -s KILL 900 nix flake update --no-warn-dirty

# M-02877: store gh's token as Apple container's ghcr.io credential, readable
# by any app without a dialog. `container registry login` creates the item with
# an ACL trusting only the running build, and Homebrew's `container` is ad-hoc
# signed (no team ID), so every `brew upgrade container` turned each image pull
# (headroom pulls on every start) into a keychain password
# dialog. gh's token has read:packages. Re-run after `gh auth login` or after
# anything runs `container registry login ghcr.io`. The attributes match what
# container itself writes; without the security domain it does not find it.
ghcr-login:
    #!/usr/bin/env bash
    set -euo pipefail
    tok="$(gh auth token)"
    security delete-internet-password -s ghcr.io -a worldofgeese >/dev/null 2>&1 || true
    security add-internet-password -A -s ghcr.io -a worldofgeese -d com.apple.container.registry -l ghcr.io -w "$tok"
    echo "ghcr.io credential stored for container (any-app access, no dialogs)"

# Root inputs M-02877 never evaluates. Every source tree nix fetches is read and
# written file by file, and on M-02877 Microsoft Defender inspects each open by
# nix and nix-daemon (~3.5 ms/file; measured 2026-09-28, a 54k-file nixpkgs
# took 8.5 min to fetch). nixarchy alone brings a third nixpkgs plus ~15
# inputs. mahakala's own `just update` still moves these. A new Linux-only
# input left off this list only costs time here; it breaks nothing.
darwin-skip-inputs := "nixarchy ewm nix-on-droid nixpkgs-nod home-manager-nod"

# Update the flake inputs M-02877 uses (topgrade's "Flake inputs" step there)
update-darwin:
    timeout -s KILL 900 nix flake update --no-warn-dirty $(jq -r --arg skip '{{ darwin-skip-inputs }}' '($skip | split(" ")) as $s | .nodes.root.inputs | keys[] | select(IN($s[]) | not)' flake.lock)

# Push this machine's closure to the worldofgeese Cachix cache so other hosts
# fetch instead of rebuilding. Reads CACHIX_AUTH_TOKEN from secretspec
# (keyring) so the token never lands in a file, argv, or shell history.
#
# Each host must push its own builds: a cache entry is per system, and mahakala
# is x86_64-linux with no aarch64-darwin capability, so it cannot populate
# anything M-02877 would consume. Run this on both.
#
# `target` is a flake attribute (built, then pushed) or an absolute store path
# or symlink to one (pushed as is). deploy-darwin passes /run/current-system:
# darwin-rebuild has just built it, and evaluating the system a second time only
# to rediscover that path cost a full evaluation per deploy.
#
# Push the current closure to Cachix
cachix-push target=default-cachix-attr:
    secretspec run --reason "push closure to worldofgeese Cachix cache" -- sh -c '\
      case "$1" in \
        /*) readlink -f "$1" ;; \
        *) nix build --no-link --print-out-paths --no-warn-dirty "$1" ;; \
      esac | cachix push worldofgeese' sh {{ quote(target) }}

# M-02877: make secretspec.age readable with no dialog at all. Creates this
# Mac's post-quantum Secure Enclave age key (access control `none`) in
# ~/.config/secretspec/se-identity.txt if it is missing. Writes
# secretspec.age.recipients with that key plus the backup key, then
# re-encrypts secretspec.age to both. The backup key (AGE-PLUGIN-PQ-1...) comes
# from stdin when piped, which is the new-Mac path:
#   pbpaste | just secretspec-se-setup
# Otherwise it comes from the Keychain item made by the earlier migration, which
# is one last dialog. Plaintext only ever passes through pipes. Commit
# secretspec.age and secretspec.age.recipients afterwards, then deploy.
# Don't run `secretspec set` between this recipe and the deploy: until then, a
# write re-encrypts to the backup key only.
#
# Re-key secretspec.age to this Mac's Secure Enclave (no prompts)
secretspec-se-setup:
    #!/usr/bin/env bash
    set -euo pipefail
    die() { printf 'secretspec-se-setup: %s\n' "$*" >&2; exit 1; }
    [ "$(uname -s)" = Darwin ] || die "Darwin only; Linux hosts keep the keyring"
    se_bin=/opt/homebrew/opt/age-plugin-se/bin
    [ -x "$se_bin/age-plugin-se" ] || brew install age-plugin-se
    export PATH="$se_bin:$PATH"
    for t in age age-keygen age-plugin-pq; do command -v "$t" >/dev/null || die "$t missing; deploy first"; done
    ident="${XDG_CONFIG_HOME:-$HOME/.config}/secretspec/se-identity.txt"
    svc="secretspec/home-manager/_provider/identity"
    if [ ! -t 0 ]; then
      backup="$(tr -d '[:space:]')"
    else
      echo "reading the backup key from the Keychain; approve the dialog once"
      backup="$(security find-generic-password -a "$USER" -s "$svc" -w)"
    fi
    [[ "$backup" =~ ^AGE-PLUGIN-PQ-1[A-Z0-9]+$ ]] || die "backup key is not an AGE-PLUGIN-PQ-1 identity"
    backup_recipient="$(printf '%s' "$backup" | ./scripts/age-pq-plugin-to-native.py | age-keygen -y)"
    [[ "$backup_recipient" == age1pq1* ]] || die "could not derive the backup recipient"
    if [ -f "$ident" ]; then
      echo "reusing Secure Enclave key $ident"
    else
      mkdir -p "$(dirname "$ident")"
      ( umask 077; age-plugin-se keygen --pq --access-control none -o "$ident" >/dev/null )
      echo "created Secure Enclave key $ident"
    fi
    se_recipient="$(sed -n 's/^# public key (post-quantum): //p' "$ident")"
    [[ "$se_recipient" == age1tagpq1* ]] || die "$ident has no post-quantum public key (need Homebrew's age-plugin-se)"
    {
      echo "# secretspec.age recipients, all post-quantum. Public keys only."
      echo "# M-02877 Secure Enclave (age-plugin-se, mlkem768p256tag); bound to this Mac"
      echo "$se_recipient"
      echo "# backup key (mlkem768x25519); the identity lives only in a password manager"
      echo "$backup_recipient"
    } > secretspec.age.recipients
    tmp="$(mktemp secretspec.age.XXXXXX)"
    trap 'rm -f "$tmp"' EXIT
    age -d -i <(printf '%s\n' "$backup") secretspec.age | age -R secretspec.age.recipients -a -o "$tmp"
    mv "$tmp" secretspec.age
    age -d -i "$ident" secretspec.age >/dev/null || die "Secure Enclave key cannot decrypt the new secretspec.age"
    echo "done: git add secretspec.age secretspec.age.recipients && git commit, then just deploy-darwin"

# Copy the secretspec.age backup key to the clipboard, so it can be pasted into
# a password manager. It never reaches the terminal, scrollback, or a file. The
# clipboard is cleared after 60 seconds. This works only while the Keychain
# item from the first migration still exists. Restore on a new Mac with:
# pbpaste | just secretspec-se-setup
#
# Copy the secretspec backup key to the clipboard
secretspec-age-backup:
    #!/usr/bin/env bash
    set -euo pipefail
    security find-generic-password -a "$USER" -s "secretspec/home-manager/_provider/identity" -w \
      | tr -d '\n' | pbcopy
    echo "backup key copied; paste it into your password manager now (clipboard clears in 60s)"
    ( sleep 60; printf '' | pbcopy ) >/dev/null 2>&1 &

# Update a single flake input
# One-command repair when a Nix-built app's macOS privacy toggle (App
# Management, Full Disk Access) keeps switching itself off. Signs the app with a
# stable local identity, clears the stale grants and opens System Settings. See
# scripts/hm-app-signing.sh. Falls back to the repo copy before the first deploy.
heal-app-permissions:
    #!/usr/bin/env bash
    set -euo pipefail
    if command -v hm-app-signing >/dev/null; then exec hm-app-signing heal; fi
    exec bash ./scripts/hm-app-signing.sh heal

# Report whether app privacy grants will survive the next rebuild.
app-permissions-status:
    #!/usr/bin/env bash
    set -euo pipefail
    if command -v hm-app-signing >/dev/null; then exec hm-app-signing status; fi
    exec bash ./scripts/hm-app-signing.sh status

update-input input:
    timeout -s KILL 900 nix flake update --no-warn-dirty {{ input }}

# Bump the pinned CachyOS (rollback) kernel in guix-packages/linux-cachyos.scm.
# linux-omarchy is bumped by hand; see the header of guix-packages/linux-omarchy.scm.
# Edits the file only -- builds nothing. Follow with `just kernel-build`.
upgrade-kernel:
    ./scripts/upgrade-cachyos-kernel.sh

# Show flake outputs
show:
    nix flake show

# Format all Nix files with alejandra
fmt:
    nix run --inputs-from . nixpkgs#alejandra -- flake.nix modules/ secrets/ guix/ guix-packages/ pkgs/

# Check Nix formatting (fails if unformatted). --inputs-from . takes alejandra
# from flake.lock, so a host and the Dagger check ci:fmt run the same release.
check-fmt:
    nix run --inputs-from . nixpkgs#alejandra -- --check flake.nix modules/ secrets/ guix/ guix-packages/ pkgs/

# ShellCheck at its default severity on scripts/*.sh, with the release from
# flake.lock. The Decapod readiness contract and the Dagger check
# ci:shellcheck run the same check.
check-shellcheck:
    nix run --inputs-from . nixpkgs#shellcheck -- scripts/*.sh guix/container-updater.sh

# The engine of the Dagger checks on a Mac: the release of
# .dagger/modules/ci/dagger-module.toml (engineVersion), pinned by digest.
# Update that engineVersion requirement, then run `dagger generate`.
dagger_engine_image := "registry.dagger.io/engine:v1.0.0-beta.27@sha256:ad121f720ed9bfb8e740f99dd783fa8472965a5e262fc64ff3ef2634cea1e6dd"

# Run the Dagger checks (`dagger check`) on a local engine in podman.
#
# On M-02877 the CLI starts its default engine in Apple's container runtime,
# and there the engine stops at once: "failed to enable forwarding: open
# /proc/sys/net/ipv4/ip_forward: read-only file system". Podman runs it
# privileged. The DNS forwarders of the podman VM do not answer an AAAA query
# for a name without IPv6 records, so each lookup waits for a time-out. So the
# engine asks a public resolver first, and the VM forwarder second. The name has
# no dagger-engine- prefix: on 2026-10-30 an engine container with that prefix
# was removed 4 seconds after a CLI exit.
dagger-check *args:
    #!/usr/bin/env bash
    set -euo pipefail
    name=den-dagger-engine
    if ! podman container exists "$name"; then
        podman run --name "$name" -d --restart always \
            -v dagger-engine-den:/var/lib/dagger --privileged \
            --dns 1.1.1.1 --dns 192.168.127.1 {{dagger_engine_image}} >/dev/null
    elif [[ "$(podman inspect -f '{{{{.State.Running}}' "$name")" != true ]]; then
        podman start "$name" >/dev/null
    fi
    DAGGER_ENGINE="container+podman://$name" dagger check {{args}}

# Install git hooks (pre-commit runs 'just check'). Also runs as a `just check`
# prerequisite, so this is idempotent and safe to re-run.
# --git-common-dir, not .git: in a linked worktree (every Decapod workspace)
# .git is a file, so `cp ... .git/hooks/` failed and took `just check` and the
# pre-commit hook down with it.
install-hooks:
    #!/usr/bin/env bash
    set -euo pipefail
    hooks="$(git rev-parse --path-format=absolute --git-common-dir)/hooks"
    mkdir -p "$hooks"
    cp .githooks/pre-commit "$hooks/pre-commit"
    chmod +x "$hooks/pre-commit"

# Build Oracle Cloud NixOS OCI qcow2 (aarch64-linux; cross-build needs binfmt)
build-oracle-image:
    #!/usr/bin/env bash
    set -euo pipefail
    nix build .#packages.aarch64-linux.oracle-image -L --out-link result/oracle-image
    qcow="$(find -L result/oracle-image -maxdepth 1 -name '*.qcow2' -print -quit)"
    if [[ -z "$qcow" ]]; then
        echo "build-oracle-image: no .qcow2 found under result/oracle-image" >&2
        exit 1
    fi
    ln -sfn "$(readlink -f "$qcow")" result/nixos.qcow2
    echo "build-oracle-image: linked result/nixos.qcow2 -> $qcow"

# Evaluate Oracle image package without building
check-oracle-image:
    nix eval --no-warn-dirty .#packages.aarch64-linux.oracle-image.drvPath

oracle-tofu-init:
    {{ tofu-r2 }} terraform/oracle init

oracle-tofu-validate:
    cd terraform/oracle && nix run nixpkgs#opentofu -- validate

oracle-tofu-fmt-check:
    cd terraform/oracle && nix run nixpkgs#opentofu -- fmt -check -recursive

oracle-tofu-fmt:
    cd terraform/oracle && nix run nixpkgs#opentofu -- fmt -recursive

oracle-tofu-plan:
    {{ tofu-r2 }} terraform/oracle plan

oracle-tofu-apply:
    {{ tofu-r2 }} terraform/oracle apply -auto-approve

oracle-tofu-output output:
    {{ tofu-r2 }} terraform/oracle output -raw {{ output }}

# Back up remote OpenTofu state from Cloudflare R2 to gopass (never commit state to git)
oracle-tofu-backup-state:
    #!/usr/bin/env bash
    set -euo pipefail
    cd /home/worldofgeese/.config/home-manager
    secret="dev/oci/oracle-cloud-nixos/terraform-state"
    backup_secret="dev/oci/oracle-cloud-nixos/terraform-state.backup"
    if ! command -v gopass >/dev/null 2>&1; then
        echo "oracle-tofu-backup-state: gopass not found" >&2
        exit 1
    fi
    if ! command -v jq >/dev/null 2>&1; then
        echo "oracle-tofu-backup-state: jq not found" >&2
        exit 1
    fi
    tmp="$(mktemp)"
    prev="$(mktemp)"
    cleanup() {
        rm -f "$tmp" "$prev"
    }
    trap cleanup EXIT
    validate_state() {
        jq -e '(.version|type=="number") and (.serial|type=="number") and (.lineage|type=="string") and (.resources|type=="array")' "$1" >/dev/null 2>&1
    }
    if ! ./scripts/tofu-r2.sh terraform/oracle state pull > "$tmp"; then
        echo "oracle-tofu-backup-state: failed to read remote state from R2" >&2
        exit 1
    fi
    if [[ ! -s "$tmp" ]] || ! validate_state "$tmp"; then
        echo "oracle-tofu-backup-state: invalid remote state from R2" >&2
        exit 1
    fi
    if gopass show "$secret" > "$prev" 2>/dev/null && [[ -s "$prev" ]] && validate_state "$prev"; then
        gopass insert -f "$backup_secret" < "$prev"
    else
        rm -f "$prev"
    fi
    gopass insert -f "$secret" < "$tmp"
    echo "oracle-tofu-backup-state: stored $secret (remote R2 state)"

# Restore remote OpenTofu state from gopass into Cloudflare R2 (disaster recovery)
oracle-tofu-restore-state:
    #!/usr/bin/env bash
    set -euo pipefail
    cd /home/worldofgeese/.config/home-manager
    secret="dev/oci/oracle-cloud-nixos/terraform-state"
    backup_secret="dev/oci/oracle-cloud-nixos/terraform-state.backup"
    if ! command -v gopass >/dev/null 2>&1; then
        echo "oracle-tofu-restore-state: gopass not found" >&2
        exit 1
    fi
    if ! command -v jq >/dev/null 2>&1; then
        echo "oracle-tofu-restore-state: jq not found" >&2
        exit 1
    fi
    tmp="$(mktemp)"
    backup_tmp="$(mktemp)"
    cleanup() {
        rm -f "$tmp" "$backup_tmp"
    }
    trap cleanup EXIT
    validate_state() {
        jq -e '(.version|type=="number") and (.serial|type=="number") and (.lineage|type=="string") and (.resources|type=="array")' "$1" >/dev/null 2>&1
    }
    if ! gopass show "$secret" > "$tmp"; then
        echo "oracle-tofu-restore-state: gopass show failed for $secret" >&2
        exit 1
    fi
    if [[ ! -s "$tmp" ]] || ! validate_state "$tmp"; then
        echo "oracle-tofu-restore-state: invalid state from $secret" >&2
        exit 1
    fi
    if gopass show "$backup_secret" > "$backup_tmp" 2>/dev/null && [[ -s "$backup_tmp" ]] && validate_state "$backup_tmp"; then
        echo "oracle-tofu-restore-state: backup remains available at $backup_secret" >&2
    else
        echo "oracle-tofu-restore-state: no valid backup in $backup_secret" >&2
    fi
    ./scripts/tofu-r2.sh terraform/oracle init -input=false
    ./scripts/tofu-r2.sh terraform/oracle state push -force "$tmp"
    echo "oracle-tofu-restore-state: restored $secret -> R2 backend"

tuwunel-tofu-init:
    {{ tofu-r2 }} terraform/fly-tuwunel init

tuwunel-tofu-validate:
    cd terraform/fly-tuwunel && nix run nixpkgs#opentofu -- validate

tuwunel-tofu-fmt-check:
    cd terraform/fly-tuwunel && nix run nixpkgs#opentofu -- fmt -check -recursive

tuwunel-tofu-fmt:
    cd terraform/fly-tuwunel && nix run nixpkgs#opentofu -- fmt -recursive

tuwunel-tofu-plan:
    {{ tofu-r2 }} terraform/fly-tuwunel plan

# Apply only the five fly_secret resources (staged secrets, no machine update).
# This recipe prompts for approval and never runs a full apply.
tuwunel-tofu-apply-secrets:
    #!/usr/bin/env bash
    set -euo pipefail
    cd /home/worldofgeese/.config/home-manager/terraform/fly-tuwunel
    if [[ -z "${FLY_API_TOKEN:-}" ]]; then
        echo "tuwunel-tofu-apply-secrets: FLY_API_TOKEN is not set" >&2
        exit 1
    fi
    if [[ -z "${CLOUDFLARE_API_KEY:-}" || -z "${CLOUDFLARE_EMAIL:-}" ]]; then
        echo "tuwunel-tofu-apply-secrets: CLOUDFLARE_API_KEY and CLOUDFLARE_EMAIL must be set" >&2
        exit 1
    fi
    if [[ -z "${TF_VAR_tuwunel_registration_token:-}" ]]; then
        echo "tuwunel-tofu-apply-secrets: TF_VAR_tuwunel_registration_token is not set" >&2
        exit 1
    fi
    "{{ tofu-r2 }}" terraform/fly-tuwunel apply \
        -target=fly_secret.registration_token \
        -target=fly_secret.registration_enable \
        -target=fly_secret.registration_grant_admin_to_first_user \
        -target=fly_secret.registration_guests_enable \
        -target=fly_secret.registration_open_registration

# Activate staged Fly secrets on swans-matrix and restart its Machine via flyctl.
# The recipe stops when no secret is staged and asks for confirmation before deploy.
tuwunel-secrets-activate:
    #!/usr/bin/env bash
    set -euo pipefail
    fly="${HOME}/.fly/bin/fly"
    if [[ ! -x "$fly" ]]; then
        echo "tuwunel-secrets-activate: flyctl not found at $fly" >&2
        exit 1
    fi
    if ! command -v jq >/dev/null 2>&1; then
        echo "tuwunel-secrets-activate: jq not found" >&2
        exit 1
    fi
    if [[ -z "${FLY_API_TOKEN:-}" ]]; then
        echo "tuwunel-secrets-activate: FLY_API_TOKEN is not set" >&2
        exit 1
    fi
    status_json="$("$fly" secrets list -a swans-matrix --json)"
    staged="$(jq -r '[.[] | select(.status != "Deployed")] | length' <<<"$status_json")"
    if [[ "$staged" == 0 ]]; then
        echo "tuwunel-secrets-activate: no staged secrets for swans-matrix"
        exit 0
    fi
    echo "tuwunel-secrets-activate: $staged staged secret(s) for swans-matrix"
    "$fly" secrets list -a swans-matrix
    printf 'Activate staged secrets and restart Machines for swans-matrix? [y/N] ' >&2
    read -r answer
    if [[ "$answer" != "y" && "$answer" != "Y" ]]; then
        echo "tuwunel-secrets-activate: aborted" >&2
        exit 1
    fi
    "$fly" secrets deploy -a swans-matrix

# Update the Fly Machine if ghcr.io/matrix-construct/tuwunel:latest moved.
tuwunel-auto-update:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ -z "${FLY_API_TOKEN:-}" ]]; then
        export FLY_API_TOKEN="$(~/.fly/bin/fly auth token 2>/dev/null)"
    fi
    FLY_BIN="${HOME}/.fly/bin/fly" scripts/tuwunel-auto-update.sh

tuwunel-tofu-output output:
    {{ tofu-r2 }} terraform/fly-tuwunel output -raw "{{ output }}"

# Back up remote OpenTofu state from Cloudflare R2 to gopass (never commit state to git)
tuwunel-tofu-backup-state:
    #!/usr/bin/env bash
    set -euo pipefail
    cd /home/worldofgeese/.config/home-manager
    secret="dev/fly/tuwunel/terraform-state"
    backup_secret="dev/fly/tuwunel/terraform-state.backup"
    if ! command -v gopass >/dev/null 2>&1; then
        echo "tuwunel-tofu-backup-state: gopass not found" >&2
        exit 1
    fi
    if ! command -v jq >/dev/null 2>&1; then
        echo "tuwunel-tofu-backup-state: jq not found" >&2
        exit 1
    fi
    tmp="$(mktemp)"
    prev="$(mktemp)"
    cleanup() {
        rm -f "$tmp" "$prev"
    }
    trap cleanup EXIT
    validate_state() {
        jq -e '(.version|type=="number") and (.serial|type=="number") and (.lineage|type=="string") and (.resources|type=="array")' "$1" >/dev/null 2>&1
    }
    if ! ./scripts/tofu-r2.sh terraform/fly-tuwunel state pull > "$tmp"; then
        echo "tuwunel-tofu-backup-state: failed to read remote state from R2" >&2
        exit 1
    fi
    if [[ ! -s "$tmp" ]] || ! validate_state "$tmp"; then
        echo "tuwunel-tofu-backup-state: invalid remote state from R2" >&2
        exit 1
    fi
    if gopass show "$secret" > "$prev" 2>/dev/null && [[ -s "$prev" ]] && validate_state "$prev"; then
        gopass insert -f "$backup_secret" < "$prev"
    else
        rm -f "$prev"
    fi
    gopass insert -f "$secret" < "$tmp"
    echo "tuwunel-tofu-backup-state: stored $secret (remote R2 state)"

# Restore remote OpenTofu state from gopass into Cloudflare R2 (disaster recovery)
tuwunel-tofu-restore-state:
    #!/usr/bin/env bash
    set -euo pipefail
    cd /home/worldofgeese/.config/home-manager
    secret="dev/fly/tuwunel/terraform-state"
    backup_secret="dev/fly/tuwunel/terraform-state.backup"
    if ! command -v gopass >/dev/null 2>&1; then
        echo "tuwunel-tofu-restore-state: gopass not found" >&2
        exit 1
    fi
    if ! command -v jq >/dev/null 2>&1; then
        echo "tuwunel-tofu-restore-state: jq not found" >&2
        exit 1
    fi
    tmp="$(mktemp)"
    backup_tmp="$(mktemp)"
    cleanup() {
        rm -f "$tmp" "$backup_tmp"
    }
    trap cleanup EXIT
    validate_state() {
        jq -e '(.version|type=="number") and (.serial|type=="number") and (.lineage|type=="string") and (.resources|type=="array")' "$1" >/dev/null 2>&1
    }
    if ! gopass show "$secret" > "$tmp"; then
        echo "tuwunel-tofu-restore-state: gopass show failed for $secret" >&2
        exit 1
    fi
    if [[ ! -s "$tmp" ]] || ! validate_state "$tmp"; then
        echo "tuwunel-tofu-restore-state: invalid state from $secret" >&2
        exit 1
    fi
    if gopass show "$backup_secret" > "$backup_tmp" 2>/dev/null && [[ -s "$backup_tmp" ]] && validate_state "$backup_tmp"; then
        echo "tuwunel-tofu-restore-state: backup remains available at $backup_secret" >&2
    else
        echo "tuwunel-tofu-restore-state: no valid backup in $backup_secret" >&2
    fi
    ./scripts/tofu-r2.sh terraform/fly-tuwunel init -input=false
    ./scripts/tofu-r2.sh terraform/fly-tuwunel state push -force "$tmp"
    echo "tuwunel-tofu-restore-state: restored $secret -> R2 backend"
