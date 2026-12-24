#!/usr/bin/env bash
# Run each night by .github/workflows/bump.yml (Dagger plan P6). Advances each
# release-tag-pinned GitHub flake input in flake.nix, updates each input of
# flake.lock, and opens or updates one pull request from the branch
# bump/flake-inputs. That pull request passes the same gates as any other:
# - The readiness inventory includes flake.lock, so the script renews
#   reviewed_sources_digest in .decapod/config.toml.
# - Decapod wants an authored change to a spec, so the script rewrites the
#   section "Flake Input Updates" of OPERATIONS.md with the nodes that changed.
# - `decapod validate` runs as CI runs it, and the script commits its spec
#   refresh.
#
# It needs GH_TOKEN (contents and pull request write) and GITHUB_REPOSITORY.
set -euo pipefail

bump_release_tags() {
  local flake_file="${1:-flake.nix}"
  python3 - "$flake_file" <<'EOF'
import json
import re
import subprocess
import sys

flake_path = sys.argv[1]
tag_re = re.compile(r"^v?\d+\.\d+(?:\.\d+)*$")
line_re = re.compile(
    r'^([^#\n]*"github:([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/)'
    r'(v?\d+\.\d+(?:\.\d+)*)(")'
)


def version_key(tag):
    return tuple(int(part) for part in tag.lstrip("v").split("."))


def is_newer_version(candidate, current):
    a = version_key(candidate)
    b = version_key(current)
    width = max(len(a), len(b))
    return a + (0,) * (width - len(a)) > b + (0,) * (width - len(b))


cache = {}


def latest_tag_fallback(owner, repo):
    proc = subprocess.run(
        ["gh", "api", f"repos/{owner}/{repo}/tags", "--jq", ".[].name"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        return None
    best = None
    for raw in proc.stdout.splitlines():
        tag = raw.strip()
        if not tag_re.match(tag):
            continue
        if best is None or is_newer_version(tag, best):
            best = tag
    return best


# Den installs Decapod from its GitHub Release assets: CI and the bump run
# scripts/install-decapod-release.sh with the locked version, and it downloads
# decapod-<arch>-<os>.tar.xz plus its .sha256. A release can be published
# before those files are uploaded (v0.201.1 on 2026-12-24 had none), and
# GitHub attaches them one by one, so bumping to it breaks the validate job
# with a 404. For these repos, take the newest non-draft, non-prerelease
# release where every file the installer can fetch is in state "uploaded".
NEEDS_ASSETS = {
    ("DecapodLabs", "decapod"): {
        f"decapod-{arch}-{os_part}.tar.xz{ext}"
        for arch in ("x86_64", "aarch64")
        for os_part in ("unknown-linux-gnu", "apple-darwin")
        for ext in ("", ".sha256")
    },
}


def latest_release_with_assets(owner, repo, required):
    proc = subprocess.run(
        ["gh", "api", f"repos/{owner}/{repo}/releases?per_page=30"],
        capture_output=True,
        text=True,
        check=False,
    )
    releases = None
    if proc.returncode == 0:
        try:
            releases = json.loads(proc.stdout)
        except ValueError:
            pass
    if not isinstance(releases, list):
        err = proc.stderr.strip().splitlines()[:1]
        detail = err[0] if err else f"exit {proc.returncode}"
        print(
            f"::warning::bump: could not list releases for {owner}/{repo}: {detail}",
            file=sys.stderr,
        )
        return None
    best = None
    for release in releases:
        tag = str(release.get("tag_name", ""))
        if release.get("draft") or release.get("prerelease") or not tag_re.match(tag):
            continue
        uploaded = {
            asset.get("name")
            for asset in release.get("assets") or []
            if asset.get("state") == "uploaded"
        }
        if not required <= uploaded:
            continue
        if best is None or is_newer_version(tag, best):
            best = tag
    if best is None:
        print(
            f"::warning::bump: no release of {owner}/{repo} has all installer assets yet",
            file=sys.stderr,
        )
    return best


def latest_release_tag(owner, repo):
    key = (owner, repo)
    if key in cache:
        return cache[key]
    if key in NEEDS_ASSETS:
        cache[key] = latest_release_with_assets(owner, repo, NEEDS_ASSETS[key])
        return cache[key]
    proc = subprocess.run(
        ["gh", "api", f"repos/{owner}/{repo}/releases/latest", "--jq", ".tag_name"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        fallback = latest_tag_fallback(owner, repo)
        if fallback is not None:
            cache[key] = fallback
            return fallback
        err = proc.stderr.strip().splitlines()[:1]
        detail = err[0] if err else f"exit {proc.returncode}"
        print(
            f"::warning::bump: could not fetch latest release for {owner}/{repo}: {detail}",
            file=sys.stderr,
        )
        cache[key] = None
        return None
    tag = proc.stdout.strip()
    if not tag_re.match(tag):
        print(
            f"::warning::bump: ignoring non-version release tag '{tag}' for {owner}/{repo}",
            file=sys.stderr,
        )
        cache[key] = None
        return None
    cache[key] = tag
    return tag


original = open(flake_path).read()
changed = False
out_lines = []

for line in original.splitlines(keepends=True):
    match = line_re.match(line)
    if not match:
        out_lines.append(line)
        continue
    prefix, owner, repo, current, suffix = match.groups()
    latest = latest_release_tag(owner, repo)
    if latest and is_newer_version(latest, current):
        line = prefix + latest + suffix + line[match.end():]
        changed = True
        print(f"bump: {owner}/{repo} {current} -> {latest}")
    out_lines.append(line)

if changed:
    open(flake_path, "w").write("".join(out_lines))
EOF
}

normalize_manifests() {
  local manifest committed
  for manifest in .decapod/managed/.manifest.json .decapod/managed/specs/.manifest.json; do
    if git cat-file -e "HEAD:${manifest}" 2>/dev/null && [[ -f "$manifest" ]]; then
      committed="$(git show "HEAD:${manifest}" | sed -n 's/.*"generated_at": "\([^"]*\)".*/\1/p' | head -1)"
      if [[ -n "$committed" ]]; then
        sed -i.bak "s/\"generated_at\": \"[^\"]*\"/\"generated_at\": \"${committed}\"/" "$manifest"
        rm -f "$manifest.bak"
      fi
    fi
  done
}

if [[ "${1:-}" == "--bump-tags-only" ]]; then
  bump_release_tags "${2:-flake.nix}"
  exit 0
fi

if [[ "${1:-}" == "--normalize-manifests-only" ]]; then
  normalize_manifests
  exit 0
fi

branch="bump/flake-inputs"
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
: "${GH_TOKEN:?GH_TOKEN is not set}"
ops=".decapod/managed/specs/OPERATIONS.md"

# Authenticated requests: the runners share their addresses, and the
# anonymous GitHub API limit is low.
NIX_CONFIG="${NIX_CONFIG:-}
access-tokens = github.com=${GH_TOKEN}"
export NIX_CONFIG

before="$(mktemp)"
cp flake.lock "$before"
bump_release_tags flake.nix
nix flake update --no-warn-dirty
if git diff --quiet -- flake.nix flake.lock; then
  echo "bump: each input of flake.lock is current"
  exit 0
fi

python3 - "$before" flake.lock "$ops" <<'EOF'
import json
import re
import sys
import time

old = json.load(open(sys.argv[1]))["nodes"]
new = json.load(open(sys.argv[2]))["nodes"]
tag_re = re.compile(r"^v?\d+\.\d+(?:\.\d+)*$")


def show(node):
    locked = node.get("locked", {})
    rev = locked.get("rev", "")[:7] or "-"
    stamp = locked.get("lastModified")
    day = time.strftime("%Y-%m-%d", time.gmtime(stamp)) if stamp else "-"
    ref = node.get("original", {}).get("ref", "")
    if ref and tag_re.match(ref):
        return f"{ref} ({rev}, {day})"
    return f"{rev} ({day})"


rows = []
for name in sorted(set(old) | set(new)):
    if name == "root":
        continue
    a, b = old.get(name), new.get(name)
    if a and b and a.get("locked") == b.get("locked"):
        continue
    before = show(a) if a else "(new)"
    after = show(b) if b else "(removed)"
    rows.append(f"| `{name}` | {before} | {after} |")

today = time.strftime("%Y-%m-%d", time.gmtime())
section = (
    "## Flake Input Updates\n\n"
    "The nightly bump (`scripts/bump-flake-inputs.sh`) rewrites this section. "
    f"On {today} it changed {len(rows)} node{'' if len(rows) == 1 else 's'} of `flake.lock`.\n\n"
    "| Node | Before | After |\n|---|---|---|\n" + "\n".join(rows) + "\n\n"
)

path = sys.argv[3]
text = open(path).read()
marker = "<!-- decapod:codebase-attestation:start -->"
start = text.find("## Flake Input Updates\n")
if start < 0:
    # The first run puts the section before the generated part.
    start = stop = text.index(marker)
else:
    # The section ends at the next "## " heading or at the generated part.
    ends = []
    heading = text.find("\n## ", start + 1)
    if heading >= 0:
        ends.append(heading + 1)
    generated = text.find(marker, start)
    if generated >= 0:
        ends.append(generated)
    stop = min(ends) if ends else len(text)
open(path, "w").write(text[:start] + section + text[stop:])
print(f"bump: {len(rows)} node(s) of flake.lock changed")
EOF

# Den, CI, and the checked-in entrypoints all use the Decapod release locked
# in flake.lock (resolved by scripts/decapod-version.sh). When the update moves
# Decapod to the latest published tag, the script installs that exact release
# from GitHub Releases and writes the entrypoints again with it. Then validate
# below writes the release into Dockerfile.decapod and the manifest. Since
# 0.125.0, validate does not overwrite the entrypoints of an older release. It
# keeps the old header, and the entrypoint check fails (the bumps of 2026-11-04
# and 2026-11-05). A rev of flake.lock can come before its release assets
# exist; then the header stays, and the next bump tries again.
pinned="$(sed -n 's/^<!-- decapod-release: \([0-9][0-9.]*\) -->$/\1/p' AGENTS.md)"
# shellcheck disable=SC2016 # Nix expands ${builtins.currentSystem}.
locked="$(scripts/decapod-version.sh)"
if [[ -n "$locked" && "$locked" != "$pinned" ]]; then
  decapod_bin="$(mktemp -d)"
  if scripts/install-decapod-release.sh "$locked" "$decapod_bin"; then
    export PATH="$decapod_bin:$PATH"
    echo "bump: Decapod ${pinned} -> ${locked}"
    # As `just decapod-refresh` does: init with --force resets
    # .decapod/config.toml, so the script puts the file back.
    keep="$(mktemp)"
    cp .decapod/config.toml "$keep"
    decapod init with --all --force --no-specs --no-ci
    cp "$keep" .decapod/config.toml
    # The rest of the script (agent.init and validate) runs this release, so
    # its directory stays until the script exits. Removing it here made the
    # bump of 2026-12-24 fail with "decapod: No such file or directory".
    # shellcheck disable=SC2064 # Expand the path now.
    trap "rm -rf '$decapod_bin'" EXIT
    rm -rf "$keep" AGENTS.md.bak CLAUDE.md.bak GEMINI.md.bak CODEX.md.bak
  else
    rm -rf "$decapod_bin"
    echo "::warning::bump: Decapod ${locked} has no release assets to install; the entrypoints stay at ${pinned}"
  fi
fi

digest="$(decapod rpc --op agent.init | grep -o '"inventory_digest": *"sha256:[0-9a-f]*"' | grep -o 'sha256:[0-9a-f]*' | head -1)"
if [[ -z "$digest" ]]; then
  echo "bump: decapod agent.init gave no inventory_digest" >&2
  exit 1
fi
# -i.bak works with GNU sed and BSD sed, so the script also runs on macOS.
sed -i.bak "s/^reviewed_sources_digest = \"sha256:[0-9a-f]*\"/reviewed_sources_digest = \"$digest\"/" .decapod/config.toml
rm -f .decapod/config.toml.bak

login="$(gh api user --jq .login)"
git config user.name "$login"
git config user.email "$(gh api user --jq .id)+${login}@users.noreply.github.com"
base="$(git rev-parse HEAD)"
git checkout -q -B "$branch"
git add flake.nix flake.lock .decapod/config.toml "$ops"
git commit -q -m "chore(flake): update the flake inputs" \
  -m "The nightly bump (.github/workflows/bump.yml). OPERATIONS.md, section Flake Input Updates, lists the nodes that changed."

validate() {
  GITHUB_ACTIONS=true CI=true DECAPOD_VALIDATE_SKIP_GIT_GATES=1 CHANGE_EVENT=pull_request \
    CHANGE_BASE="$base" CHANGE_HEAD="$(git rev-parse HEAD)" decapod validate --refresh-specs
}
# Normalize generated_at when a manifest exists in both HEAD and the working
# tree (Decapod 0.183+ uses .decapod/managed/.manifest.json; older releases
# used .decapod/managed/specs/.manifest.json).
no_drift() {
  normalize_manifests
  git diff --quiet -- . ':!.decapod/governance/' ':!.decapod/governance.json'
}
validate
# validate refreshes the specs. After a new Decapod, the entrypoints from init
# (.gitignore, README.md, AGENTS/CLAUDE/CODEX/GEMINI.md) may also change, and
# files under .decapod/managed (including Dockerfile.decapod and .manifest.json)
# may be added or removed.
if ! no_drift; then
  git add -A -- .decapod/managed
  for f in AGENTS.md CLAUDE.md CODEX.md GEMINI.md .gitignore README.md; do
    [[ -e "$f" ]] && git add -- "$f"
  done
  git commit -q --amend --no-edit
  validate
  if ! no_drift; then
    echo "bump: the specs still drift after their refresh" >&2
    git diff --stat -- . ':!.decapod/governance/' ':!.decapod/governance.json' >&2
    exit 1
  fi
fi
# The governance records of validate stay out of the commit.
git checkout -q -- .

gh auth setup-git
git push -q --force origin "HEAD:refs/heads/$branch"
body="The nightly bump updated release tags in \`flake.nix\` and locked inputs in \`flake.lock\` (.github/workflows/bump.yml). OPERATIONS.md, section Flake Input Updates, lists each node that changed. This pull request passes the same gates as any other: den/dagger-check, validate, the Codex review and the merge rules."
open_pr="$(gh pr list -R "$repo" --head "$branch" --state open --json number --jq '.[0].number // empty')"
if [[ -n "$open_pr" ]]; then
  gh pr edit "$open_pr" -R "$repo" --body "$body" >/dev/null
  echo "bump: updated pull request #$open_pr"
else
  gh pr create -R "$repo" --base main --head "$branch" --title "chore(flake): update the flake inputs" --body "$body"
fi
