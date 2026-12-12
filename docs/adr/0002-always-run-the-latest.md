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

- A flake input follows a branch. `just update` moves `flake.lock` to the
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

We read each point below in the code on 2026-12-12.

- `just deploy-mahakala-hm` runs `just update` before it switches Home
  Manager (`Justfile:31-33`). `just update` runs `nix flake update`
  (`Justfile:581-582`). `just deploy-mahakala` and `just deploy-paphos` also
  run `just update` (`Justfile:23-28`, `Justfile:247-249`).
- `just deploy-mahakala-guix` runs `just guix-pull-home` before it
  reconfigures Guix Home (`Justfile:124-126`). That recipe runs `guix pull`
  with the repository `guix/channels.scm` (`Justfile:132-133`).
- `guix/channels.scm` follows the `master` branch of guix and nonguix, the
  `trunk` branch of rosenthal, and the default branch of rde. The `(commit
  ...)` line for guix is a comment (`guix/channels.scm:6`).
- `guix/container-updater.sh` runs as the `container-updater` Shepherd
  service (`guix/home-configuration.scm:758-783`). Once a day it pulls each
  image. If the image changed and the service runs, it restarts the
  container.
- The images use `:latest`. Signet uses
  `ghcr.io/signet-ai/signet:latest` (`guix/home-configuration.scm:86`).
  Headroom uses `ghcr.io/headroomlabs-ai/headroom:latest` (`gateway.json:51`).
  On M-02877, the headroom agent pulls that image at each start
  (`modules/M-02877/darwin.nix:27-35`). Since 2026-12-01, mahakala runs no
  headroom, so signet is the only container that `container-updater` watches
  (`guix/home-configuration.scm:96-99`).

## Pins that exist on 2026-12-12

These pins were in den before this decision. Each has a reason in a comment.
None has all four parts of a hold yet. Bead `home-manager-832c.32` tracks the
work to give each pin its four parts or to delete it.

| pin | where | reason in the comment |
|---|---|---|
| `decapod` on tag `v0.183.0` | `flake.nix:37` | the binary cache holds release builds only |
| `pr-reviewer` on tag `v0.2.9` | `flake.nix:42` | den pins its releases |
| `neomacs` on tag `v0.0.22` | `flake.nix:107` | the binary cache holds release builds only |
| `nixpkgs-nod`, `home-manager-nod`, `nix-on-droid` on fixed revisions and `release-24.05` | `flake.nix:88-98` | lift when nix-on-droid merges PR #529 |
| CachyOS kernel `7.1.5` | `guix-packages/linux-cachyos.scm:20` | a Guix package needs a source hash; `just upgrade-kernel` moves it |

## Alternatives rejected

**Pin everything and bump on a schedule.** This gives a reproducible build
and an easy rollback. The owner policy rules it out. Pins drift behind, and
a bump that waits for a schedule often does not occur.

**Pin silently when an upstream release breaks.** This fixes one deploy and
hides the reason. The next agent cannot know when to remove the pin. The
openclaw-config policy also forbids it.

## Consequences

- An upstream break can arrive on any deploy, because each deploy takes the
  newest inputs. A `just deploy-mahakala-hm` after a bad nixpkgs commit will
  fail or deploy the bad change.
- The answer to an upstream break is a hold with a lift condition. It is never
  a silent pin.
- Rollback comes from the previous profile generation, not from an older pin.
  Home Manager and Guix Home both keep their earlier generations.
- Images have no digest pin, so an image change has no rollback by an edit.
  `container-updater` snapshots `~/.agents/memory` before it restarts signet
  for this reason.
- A reviewer can reject any new pin that has no hold record.
