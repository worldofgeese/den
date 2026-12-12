# ADR 0002 — Always run the latest

- Status: accepted
- Date: 2026-12-12
- Bead: `home-manager-832c.31`
- Supersedes: nothing

## Context

On 2026-12-11 the owner, Tao, said: "I always want latest of everything all
the time. And that should be in our docs or decisions somewhere."

The home server repository, openclaw-config, already records this policy.
Its `docs/runbooks/marble.md` says "Images: floating tags, no pins (owner
policy, 2026-11-27)". Its `AGENTS.md` invariant 7 says that images float and
that a `# marble-hold:` line is the only exception. The NAS database images
that need migrations are its stated exception.

Den had no such record. An agent that read den could not know that a pin is
an exception that needs a reason. Some pins in den have a reason in a comment,
but no pin has a date, an owner, or a lift condition in a fixed form.

## Decision

Every flake input, Guix channel, package, tool, container image and base
image in den follows its newest release or its moving tag.

- A flake input follows a branch, or a release tag that the nightly bump
  moves to the newest release. `nix flake update` moves `flake.lock` to the
  newest revision of each input.
- A Guix channel follows a branch, with no `(commit ...)` field.
- A container image or a base image uses a moving tag such as `:latest`. Do
  not use an exact version tag or a digest.
- A package or a tool comes from a flake input or a Guix channel, so it moves
  when its source moves.

The only exception is a recorded hold. A hold has four parts:

1. the reason for the hold;
2. the issue, pull request or release that lifts the hold;
3. the date when the hold started;
4. the owner of the hold.

Write the hold in a comment beside the pin, so that the reason and the pin
change together. Also file a bead for it, so that someone removes the pin when
the lift condition is true. A pin without these four parts is a defect, not a
hold.

## How den already does this

We read each point below in the code on 2026-12-12. The citations name the
recipe, the script or the symbol, because line numbers change with each edit.

- On mahakala and paphos, the deploy updates the flake inputs first.
  The `deploy-mahakala-hm` recipe in `Justfile` runs `just update` before it
  switches Home Manager. The `update` recipe runs `nix flake update`. The
  `deploy-mahakala` and `deploy-paphos` recipes also run `just update`.
- On M-02877, the deploy does not update the flake inputs. The `deploy-darwin`
  recipe builds the checkout as it is, after `scripts/deploy-freshness.sh`
  makes sure that the checkout contains `origin/main`. The inputs move through
  the nightly bump pull request: `.github/workflows/bump.yml` runs
  `scripts/bump-flake-inputs.sh` each night. So M-02877 also gets the latest
  inputs, at most one day late, and only after CI checked them. This is the
  "Pull Requests Merge Only Within Fixed Rules" rule in
  `.decapod/managed/specs/INTENT.md` (plan P6).
- `scripts/bump-flake-inputs.sh` also moves each release-tag input in
  `flake.nix` to the newest release of its repository (`bump_release_tags`).
  So `decapod`, `pr-reviewer` and `neomacs` follow the newest release. They
  stay on tags because their binary caches hold release builds only.
- The `deploy-mahakala-guix` recipe runs `just guix-pull-home` before it
  reconfigures Guix Home. The `guix-pull-home` recipe runs `guix pull` with
  the repository `guix/channels.scm`.
- `guix/channels.scm` follows the `master` branch of guix and nonguix, the
  `trunk` branch of rosenthal, and the default branch of rde. The `(commit
  ...)` line for guix is a comment.
- `guix/container-updater.sh` runs as the `container-updater` Shepherd
  service in `guix/home-configuration.scm`. Once a day it pulls each image.
  If the image changed and the service runs, it restarts the container.
- The images use `:latest`. Signet uses `ghcr.io/signet-ai/signet:latest`
  (`signet-image` in `guix/home-configuration.scm`). Headroom uses
  `ghcr.io/headroomlabs-ai/headroom:latest` (`headroom.image` in
  `gateway.json`). On M-02877, the headroom agent pulls that image at each
  start (`pullOrCached` in `modules/M-02877/darwin.nix`). Since 2026-12-01,
  mahakala runs no headroom. So signet is the only entry in `oci-containers`,
  the list that `container-updater` watches.

## Pins that exist on 2026-12-12

These pins were in den before this decision. None had all four parts of a
hold. Bead `home-manager-832c.32` tracks the work to give each pin its four
parts or to delete it. The "status" column records the result.

| pin | where | what the comment said | status |
|---|---|---|---|
| `nixpkgs-nod` and `home-manager-nod` on fixed revisions, `nix-on-droid` on the `release-24.05` branch | `flake.nix` | "Remove these pins once nix-on-droid merges PR #529". No date and no owner. The nightly bump does not move fixed revisions. | Deleted on 2026-12-12. PR #529 merged on 2026-08-21. `nix-on-droid` now follows its `master` branch and the root `nixpkgs` and `home-manager` inputs. |
| CachyOS kernel `7.1.5` | `%cachyos-version` in `guix-packages/linux-cachyos.scm` | "To upgrade: just upgrade-kernel". It gave no reason to stay on this version. No deploy recipe ran `just upgrade-kernel`. | Open. No host uses it, so we plan to delete it. A delete changes the Decapod proof contract, and the owner must approve that change first (bead `home-manager-832c.36`). |
| omarchy kernel `7.2.15` at a fixed omarchy-pkgs commit | `%omarchy-version` and `%omarchy-pkgs-commit` in `guix-packages/linux-omarchy.scm` | how to bump by hand. It gives no reason to stay on this version. | Bumped by hand to `7.3.6` at omarchy-pkgs `382d2c49` in pull request #251. The commit stays fixed, because Guix needs a content hash for each source. The nightly bump does not move it, so each bump is by hand until bead `home-manager-832c.37` automates it. |

## Alternatives rejected

**Pin everything and bump on a schedule.** This gives a reproducible build
and an easy rollback. The owner policy rules it out. Pins drift behind, and
a bump that waits for a schedule often does not occur.

**Pin silently when an upstream release breaks.** This fixes one deploy and
hides the reason. The next agent cannot know when to remove the pin. The
openclaw-config policy also forbids it.

## Consequences

- An upstream break can arrive on any deploy of mahakala or paphos, because
  each of those deploys takes the newest inputs. A `just deploy-mahakala-hm`
  after a bad nixpkgs commit will fail or deploy the bad change. On M-02877,
  the same break arrives one day later, unless CI on the bump pull request
  stops it.
- The answer to an upstream break is a hold with a lift condition. It is never
  a silent pin.
- Rollback comes from the previous profile generation, not from an older pin.
  Home Manager and Guix Home both keep their earlier generations.
- Images have no digest pin, so an image change has no rollback by an edit.
  `container-updater` snapshots `~/.agents/memory` before it restarts signet
  for this reason.
- We accept the supply-chain risk on purpose. `container-updater` pulls
  third-party images each day and restarts them with no digest check and no
  review. Signet holds `~/.agents/memory`. If an upstream image or release is
  compromised, the change reaches that service with no person in the path.
  The same is true for each flake input that a mahakala or paphos deploy
  updates.
- A reviewer can reject any new pin that has no hold record.
