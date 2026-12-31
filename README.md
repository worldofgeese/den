# Den

[![🦀 Decapod](https://img.shields.io/badge/🦀%20Decapod-v0.207.1-dc2626)](https://github.com/DecapodLabs/decapod)

Unified Nix infrastructure for all my machines. Built on [Den](https://github.com/vic/den) (aspect-oriented flake-parts framework) with [import-tree](https://github.com/vic/import-tree) for automatic module discovery.

## What you get

**Shell & terminal:** zsh (macOS) / bash (Linux) with autocompletions, syntax highlighting, Starship prompt (Dracula theme), Superlogical Rex

All six targets install the Rex CLI and server. M-02877 also installs the
native Rex app. Linux and Android still need a terminal window or an SSH
client. Omarchy supplies Foot and keeps tmux as a runtime dependency.
Before switching, save work in existing WezTerm and local tmux sessions.
Rex does not import them.

**Modern coreutils:** eza, bat, fd, ripgrep, dust, duf, procs, sd, fzf, zoxide, broot, delta (side-by-side diffs)

**History & snippets:** atuin (fuzzy synced shell history), navi, pet, cheat

**Development:** Node.js, Rust (via rustup), Python (via uv), Bun, .NET, Go tooling, Neovim, Zed, Doom Emacs

**Cloud & infra:** kubectl, Helm, Flux, AWS CLI, Azure CLI, Pulumi, OpenShift, krew, kubie, saml2aws

**Git:** GPG/SSH commit signing, LFS, lazygit, delta, gh + gh-dash

**Containers:** Podman, Docker Compose, DevPod, Distrobox, Kind

**macOS extras:** Homebrew management, Touch ID for sudo, system defaults, AeroSpace tiling, Lix as Nix implementation

**Upgrades:** Run `topgrade --yes` to update everything in one go (Nix, Guix, Homebrew, Doom Emacs, Flatpak — then auto-GC)

## Hosts

| Host | Platform | Description |
|------|----------|-------------|
| **mahakala** | x86_64-linux | Personal workstation — Guix System + Guix Home + Home Manager |
| **M-02877** | aarch64-darwin | Work MacBook — nix-darwin + Home Manager + Homebrew |
| **paphos** | x86_64-linux | Home server — NixOS, Forgejo, Forgesync, Tailscale, agenix secrets ([docs/paphos/](docs/paphos/)) |
| **pixel-fold** | aarch64-linux | Android phone — nix-on-droid (proot, not NixOS) |
| **deck** | x86_64-linux | Steam Deck — standalone Home Manager with Rex |
| **oracle** | aarch64-linux | Oracle Cloud Free Tier A1.Flex — OCI image, OpenTofu, Tailscale peer relay ([docs/oracle/](docs/oracle/), [terraform/oracle/README.md](terraform/oracle/README.md)) |

## Prerequisites

- [Nix](https://nixos.org/download/) (or [Lix](https://lix.systems/install/)) with flakes enabled
- [just](https://github.com/casey/just) (optional, for deploy shortcuts)
- Platform-specific: `darwin-rebuild` (macOS), `nixos-rebuild` (NixOS), `nix-on-droid` (Android), `guix` (Guix System)

## Nix binary caches

Den uses the official Nix cache plus the signed caches in `nix-caches.conf`.
GitHub Actions, Dagger and the six targets read the same list. A cache hit
needs an exact store path, so keep the upstream pins for Neomacs and Decapod.
Run `nix config show substituters` after switching to check the active URLs.

Review each new key before deploying. A signer can supply **any** store path,
not only its own packages. On Steam Deck, Home Manager manages the user's
`~/.config/nix/nix.conf` and enables flakes and the Nix CLI. Back up an
existing file and migrate custom settings before switching. If the Deck
runs a multi-user Nix daemon, its administrator must also install the
reviewed settings in `/etc/nix/nix.conf` and restart the daemon. A user file
cannot grant that trust.

## Local Decapod version

CI uses the Decapod release in `flake.lock`. If your shell has the direnv hook,
review `.envrc`, `flake.nix` and `flake.lock` before you run `direnv allow`.
Approval lets later changes to the flake or lock trigger a Nix build and select
a new executable without another prompt. Use a separate, unapproved worktree
for untrusted branches. Approve each trusted worktree, including those under
`.decapod/workspaces/`, before you refresh specs. Nix can
take time to fetch or build the package on first use. Check `command -v decapod`:
it should point into that checkout’s `.direnv/decapod/bin`.

Direnv reloads when the flake or lock changes. If it reports an error, stop
before you refresh specs. Fix the error and run `direnv reload`. For a process
without a shell hook, use `direnv exec . decapod validate` after approval.

## Quick start

### macOS (M-02877)

```bash
# Install Lix
curl -sSf -L https://install.lix.systems/lix | sh -s -- install

# Clone
git clone https://github.com/worldofgeese/den.git ~/.config/home-manager
cd ~/.config/home-manager

# First apply (bootstrap nix-darwin)
nix flake update
sudo -H nix run nix-darwin -- switch --flake .#M-02877

# Subsequent applies
just deploy-darwin
```

After the first successful rebuild, open a new terminal to pick up the shell configuration.

### Linux workstation (mahakala)

mahakala runs Guix System as its base OS with Nix Home Manager layered on top.

```bash
# Ensure Nix is installed with flakes
# Clone to the expected path
git clone https://github.com/worldofgeese/den.git ~/.config/home-manager
cd ~/.config/home-manager

# Deploy all three layers
just deploy-mahakala
```

### NixOS server (paphos)

```bash
# From any machine with SSH access to paphos
just deploy-paphos
```

### Oracle Cloud Free Tier (oracle)

Scaffold and operations docs: [docs/oracle/](docs/oracle/). OpenTofu details: [terraform/oracle/README.md](terraform/oracle/README.md).

```bash
just build-oracle-image
cp terraform/oracle/terraform.tfvars.example terraform/oracle/terraform.tfvars
# edit terraform.tfvars (private_key_path, OCIDs, bucket, image_path, ssh_public_key)
just oracle-tofu-init
just oracle-tofu-plan
just oracle-tofu-apply   # explicit — not run automatically
just oracle-tofu-backup-state   # gopass backup — run after apply
just deploy-oracle       # after instance exists — remote nixos-rebuild
```

### Android (pixel-fold)

Must be run on-device from the Nix-on-Droid app (not over SSH — activation requires a real terminal):

```bash
git clone https://github.com/worldofgeese/den.git ~/.config/home-manager
cd ~/.config/home-manager
nix-on-droid switch --flake .#pixel-fold
```

## Deploying

```bash
# Everything on mahakala (Guix System + Guix Home + Home Manager)
just deploy-mahakala

# Only Home Manager on mahakala
just deploy-mahakala-hm

# Only Guix Home
just deploy-mahakala-guix

# Only Guix System (requires sudo)
just deploy-mahakala-system

# Work MacBook (nix-darwin)
just deploy-darwin

# Home server (remote NixOS)
just deploy-paphos

# Oracle Cloud NixOS (remote aarch64)
just deploy-oracle

# Android phone (on-device only)
just deploy-pixel-fold
```

Manual fallback (run only if `just` is unavailable):

```bash
home-manager switch --flake .#worldofgeese              # mahakala HM
darwin-rebuild switch --flake .#M-02877                 # macOS
nixos-rebuild switch --flake .#paphos --target-host paphos --use-remote-sudo
nix-on-droid switch --flake .#pixel-fold                # Android (on-device)
sudo guix system reconfigure guix/system.scm            # Guix System
guix home reconfigure guix/home-configuration.scm       # Guix Home
```

There are also shell aliases on M-02877:

```bash
fleek-apply     # hostname-agnostic darwin-rebuild
apply-M-02877   # same thing, explicit
```

## Upgrading

### Everything at once

```bash
topgrade --yes
```

On mahakala, topgrade delegates the Nix and Guix work to the Justfile rather than its own built-in modules: its `nix`, `home_manager`, `guix`, `system`, and several other modules are disabled in `workstation.nix`, and pre-commands run `just upgrade-kernel` (CachyOS kernel metadata) then `just deploy-mahakala` (Guix System + Guix Home + Home Manager, including flake input and pinned Rust tool updates). topgrade itself then handles Doom Emacs, Distrobox, Homebrew-in-distrobox, and post-run garbage collection across Nix, Guix, Flatpak, and Podman. On M-02877 it runs `just update-darwin` (every flake input except the Linux-only ones listed in `darwin-skip-inputs`) and then `just deploy-darwin`; its built-in VS Code, VS Code Insiders, Cursor and Microsoft Office steps are disabled because those apps update themselves, and its macOS `system` step is disabled because installing OS updates needs an admin password and Jamf/Nudge manage them.

### Just the Nix configuration

```bash
cd ~/.config/home-manager && just update
just deploy-darwin   # or deploy-mahakala-hm, etc.
```

### A single flake input

```bash
just update-input nixpkgs
```

### Updating den

```bash
# Update den to latest
nix flake update den

# Verify evaluation passes
nix eval .#darwinConfigurations.M-02877.config.home-manager.users --apply builtins.attrNames

# Build and switch
darwin-rebuild build --flake .#M-02877
sudo darwin-rebuild switch --flake .#M-02877
```

If eval fails after an update, check den's changelog and docs for migration notes:
- https://github.com/denful/den/releases
- https://den.oeiuwq.com

Key things to know about our den usage:
- `den.batteries.define-user` auto-sets `home.username` and `home.homeDirectory` based on host class
- `den.schema.user.classes = [ "homeManager" ]` enables automatic HM forwarding for all users
- Never manually import `darwinModules.home-manager` or wire `home-manager.users.<name>` — den handles forwarding from `den.aspects.<user>.homeManager` automatically

### Upgrading Lix (macOS)

Lix comes from `pkgs.lixPackageSets.latest.lix`. Bump nixpkgs to get a newer Lix:

```bash
just update-input nixpkgs
just deploy-darwin
nix --version  # reflects the new Lix
```

Don't run `nix upgrade-nix` — it doesn't know about Lix's release channel.

## Architecture

Every `.nix` file under `modules/` is automatically imported as a top-level [flake-parts](https://flake-parts.hercules-ci.com/) module (via import-tree). Files prefixed with `_` are skipped.

### Key concepts

- **`den.hosts.<system>.<hostname>`** — Declares a full system (NixOS or nix-darwin) with users
- **`den.homes.<system>.<username>`** — Declares standalone Home Manager configs (no system management)
- **`den.aspects.<name>`** — Reusable feature bundles with `.nixos`, `.darwin`, and `.homeManager` sub-attributes
- **`den.default`** — Global settings applied to all hosts/homes

**Exception:** pixel-fold bypasses the Den framework entirely because nix-on-droid requires its own `nixOnDroidConfiguration` builder that is incompatible with flake-parts host wiring. It uses a raw `flake.nixOnDroidConfigurations` output and does not receive global Den defaults or aspects.

### Module layout

```
modules/
├── dendritic.nix        # Imports Den framework
├── hosts.nix            # Host/home declarations
├── defaults.nix         # Global defaults + aspect wiring
├── worldofgeese.nix     # Shared user aspect (git, shell tools, direnv, atuin)
├── deck.nix             # Standalone Home Manager baseline (Steam Deck)
├── git-common.nix       # Shared git settings aspect (hosts add identity)
├── terminal.nix         # Shared terminal UX (Dracula delta, previews, persistence)
├── shared-devtools.nix  # Dev tooling shared by mahakala + M-02877
├── workstation.nix      # Desktop/dev packages + topgrade
├── ssh.nix              # Fleet SSH matchBlocks (Tailscale hostnames)
├── server.nix           # Reusable NixOS server aspect
├── overlays.nix         # Nixpkgs overlays (devenv, decapod)
├── mahakala.nix         # Wires worldofgeese → workstation + ssh (mahakala-specific)
├── M-02877/
│   ├── darwin.nix       # macOS system (Lix, Homebrew, Touch ID, zsh, system defaults)
│   └── dktaohan.nix     # Work user (separate git identity, full dev toolchain)
├── paphos/
│   ├── system.nix       # Auto-upgrade, users, sudo, boot
│   ├── hardware.nix     # Disks, LUKS, Dropbear initrd SSH
│   ├── networking.nix   # Tailscale, openssh, locale
│   └── forgejo.nix      # Forgejo + Forgesync + agenix secrets
├── oracle/
│   ├── _configuration.nix # OCI guest: ssh, cloud-init, firewall 22 (import-tree skipped)
│   └── image.nix        # packages.aarch64-linux.oracle-image + nixosConfigurations.oracle
└── pixel-fold/
    ├── system.nix       # nix-on-droid config (custom flake output, pinned inputs)
    └── _home.nix        # Home Manager config (skipped by import-tree, loaded by system.nix)
```

## Secrets

Secrets are managed with [agenix](https://github.com/ryantm/agenix). Encrypted `.age` files live in `secrets/` and are decrypted at activation time on the target host.

To edit a secret:

```bash
nix run github:ryantm/agenix -- -e secrets/forgejo-runner-token.age
```

Keys authorized to decrypt are declared in `secrets/secrets.nix`.

[secretspec](https://secretspec.dev) holds per-user API secrets, which are declared in `secretspec.toml`. Every secret goes through the `personal` provider alias. Home Manager (`modules/shared-devtools.nix`) generates `~/.config/secretspec/config.toml` on each host to define it:

- **M-02877:** `personal` is `secretspec.age`, an age-encrypted file committed next to `secretspec.toml`. It is encrypted to the two post-quantum public keys in `secretspec.age.recipients`:
  - this Mac's **Secure Enclave** key (`age-plugin-se`, Homebrew). It decrypts with no dialog and never touches the Keychain, so secretspec rebuilds no longer prompt ([cachix/secretspec#438](https://github.com/cachix/secretspec/issues/438)).
  - a **backup** key that lives only in your password manager.
- **Linux hosts:** `personal` is the system keyring.

The Secure Enclave key can't leave the machine, and it has no access control, so any process running as you can decrypt while on this Mac. The backup key is the only way to read the file anywhere else. Keep it in a password manager.

On a new or rebuilt Mac, deploy, then re-key the file to that Mac's Secure Enclave:

```bash
pbpaste | just secretspec-se-setup   # after copying the backup key from the password manager
git add secretspec.age secretspec.age.recipients && git commit
```

After `just secretspec-se-setup`, `secretspec set NAME` writes to both recipients as usual.

## Guix

The `guix/` directory contains GNU Guix configurations for the mahakala workstation (system + home). These are managed independently from Nix. Use the Justfile recipes:

```bash
just deploy-mahakala-guix     # Guix Home only
just deploy-mahakala-system   # Guix System only (requires sudo)
```

Manual fallback (run only if `just` is unavailable):

```bash
sudo guix system reconfigure guix/system.scm
guix home reconfigure guix/home-configuration.scm
```

Guix manages: kernel, desktop environment (GNOME), system services (PipeWire, GPG agent, dbus), fonts, and desktop packages (Emacs, Podman, Steam, browsers).

Nix Home Manager manages: shell development tools, overlays, direnv, starship, atuin, and dev-oriented CLI packages.

The two coexist via `~/.nix-profile` being sourced in the Guix shell profile.

## nix-on-droid pinning

The pixel-fold configuration uses pinned versions of nixpkgs and home-manager (`nixpkgs-nod` and `home-manager-nod` inputs) rather than following the main nixpkgs-unstable. This works around a [proot pty bug](https://github.com/nix-community/nix-on-droid/issues/495) where glibc 2.42's `TCGETS2` ioctl causes "getting pseudoterminal attributes: Permission denied" during activation.

The pins match nix-on-droid release-24.05's tested versions. Remove them once [PR #529](https://github.com/nix-community/nix-on-droid/pull/529) (proot-termux update) is merged and you can reinstall from a new bootstrap zip.

**Important:** `nix-on-droid switch` must be run on-device (from the Nix-on-Droid app), not over SSH — the activation step requires a proper terminal.

## Troubleshooting

### `error: getting status of '/nix/store/.../flake.nix': No such file or directory`

Nix flakes require all referenced files to be tracked by git:

```bash
git add -A && git commit -m "track new files"
```

### `Unexpected files in /etc` on first macOS apply

The Lix installer's `/etc/nix/nix.conf` conflicts with nix-darwin. Move it aside:

```bash
sudo mv /etc/nix/nix.conf /etc/nix/nix.conf.before-nix-darwin
just deploy-darwin
```

### `experimental Lix feature 'nix-command' is disabled`

Happens during bootstrap before nix-darwin writes its own nix.conf. Pass the flag inline:

```bash
sudo -H nix --extra-experimental-features "nix-command flakes" run nix-darwin -- switch --flake .
```

After the first successful rebuild this goes away.

### Hash mismatch / stale lock file

```bash
nix flake update
```

### Guix activation fails with "Read-only file system" on `~/.ssh/`

This happens when Home Manager's `programs.ssh` creates symlinks in `~/.ssh/` that Guix's activation script then tries to `chmod`. The Guix config already skips symlinks — if you see this, ensure `guix/home-configuration.scm` has the `(unless (symbolic-link? file) ...)` guard in the ssh-permissions service.

### nix-on-droid "getting pseudoterminal attributes: Permission denied"

This is the proot pty bug. Ensure you're using the pinned inputs (`nixpkgs-nod` / `home-manager-nod`). If you've accidentally updated the lock, restore the pins:

```bash
nix flake update nixpkgs-nod home-manager-nod nix-on-droid
```

If you see this after a Nix-on-Droid app update, you may need to reinstall from a fresh bootstrap zip (wipes app data).

## Uninstall

### macOS (nix-darwin + Lix)

```bash
nix --extra-experimental-features "nix-command flakes" run nix-darwin#darwin-uninstaller
/nix/lix-installer uninstall
```

If you get "volume in use":

```bash
sudo diskutil unmountDisk force /nix && sudo diskutil apfs deleteVolume "Nix Store"
```

### Linux (Home Manager + Nix)

```bash
home-manager uninstall
/nix/nix-installer uninstall  # or /nix/lix-installer uninstall
```

### nix-on-droid

Uninstall the Nix-on-Droid app from Android settings.

## Reference

- [Home Manager manual](https://nix-community.github.io/home-manager/)
- [Home Manager options search](https://home-manager-options.extranix.com/)
- [nix-darwin manual](https://daiderd.com/nix-darwin/manual/index.html)
- [Den framework](https://github.com/vic/den)
- [nix-on-droid](https://github.com/nix-community/nix-on-droid)
- [GNU Guix manual](https://guix.gnu.org/manual/)
- [agenix](https://github.com/ryantm/agenix)
- [secretspec](https://secretspec.dev)
