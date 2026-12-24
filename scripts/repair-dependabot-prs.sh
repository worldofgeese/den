#!/usr/bin/env bash
# Repair open Dependabot pull requests so their dependency bumps pass the
# Decapod validation gate. Dependabot cannot change the authored spec prose
# that a pull request must change.
#
# The workflow .github/workflows/dependabot-spec-repair.yml runs this script
# from main with DEN_SHEPHERD_TOKEN. The script runs no code from a pull
# request branch. It edits only .decapod/managed, merges main when the branch
# is behind, pushes a fast-forward repair on top of the dependency commits,
# and never force-pushes.
#
# It needs GITHUB_REPOSITORY and GH_TOKEN (contents and pull request write).
set -euo pipefail

repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
: "${GH_TOKEN:?GH_TOKEN is not set}"

gh auth setup-git
login="$(gh api user --jq .login)"
git config --global user.name "$login"
git config --global user.email "$(gh api user --jq .id)+${login}@users.noreply.github.com"

tmp_root="$(mktemp -d)"
trap 'rm -rf "$tmp_root"' EXIT

pr_list="$tmp_root/prs.json"
gh pr list -R "$repo" --author app/dependabot --state open --limit 100 \
  --json number,title,headRefName,headRefOid,baseRefName,author,files \
  >"$pr_list"

is_allowed_file() {
  local file="$1"
  [[ "$file" =~ ^\.github/workflows/[^/]+\.ya?ml$ ]] && return 0
  [[ "$file" == ".dagger/modules/ci/go.mod" ]] && return 0
  [[ "$file" == ".dagger/modules/ci/go.sum" ]] && return 0
  [[ "$file" =~ ^terraform/[^/]+/\.terraform\.lock\.hcl$ ]] && return 0
  [[ "$file" =~ ^terraform/[^/]+/[^/]+\.tf$ ]] && return 0
  [[ "$file" =~ ^\.decapod/managed/specs/[^/]+\.md$ ]] && return 0
  [[ "$file" == ".decapod/managed/.manifest.json" ]] && return 0
  [[ "$file" == ".decapod/managed/specs/.manifest.json" ]] && return 0
  [[ "$file" == ".decapod/managed/Dockerfile.decapod" ]] && return 0
  return 1
}

has_material_spec_change() {
  local work="$1" base="$2" head="$3"
  local -a spec_files=()
  mapfile -d '' spec_files < <(
    git -C "$work" diff --name-only -z "$base" "$head" -- '.decapod/managed/specs/*.md'
  )
  if (( ${#spec_files[@]} == 0 )); then
    return 1
  fi
  python3 - "$work" "$base" "$head" "${spec_files[@]}" <<'PY'
import re
import subprocess
import sys

work, base, head = sys.argv[1], sys.argv[2], sys.argv[3]
paths = sys.argv[4:]
generated = re.compile(
    r"<!-- decapod:codebase-(contract|attestation):start -->"
    r".*?"
    r"<!-- decapod:codebase-\1:end -->\n?",
    re.DOTALL,
)


def authored(ref, path):
    proc = subprocess.run(
        ["git", "-C", work, "show", f"{ref}:{path}"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        return ""
    return generated.sub("", proc.stdout)


for path in paths:
    if authored(base, path) != authored(head, path):
        sys.exit(0)
sys.exit(1)
PY
}

add_repair_record() {
  # No branch head in the record: every later push or sync moves the head,
  # so a recorded SHA is stale at once (reviewers flagged it on #258 and #260).
  local ops="$1" number="$2" branch="$3" title="$4" today="$5"
  shift 5
  python3 - "$ops" "$number" "$branch" "$title" "$today" "$@" <<'PY'
import re
import sys

path, number, branch, title, today = sys.argv[1:6]
files = sys.argv[6:]
text = open(path).read()
heading = "### Dependency updates\n"
start = text.find(heading)
if start < 0:
    raise SystemExit("repair: OPERATIONS.md has no Dependency updates section")
start += len(heading)
title = " ".join(title.split())
file_list = ", ".join(f"`{name}`" for name in files)
record = (
    f"- Dependabot repair on {today}: pull request #{number} "
    f"(branch `{branch}`) changed {file_list}. "
    f"The pull request title is \"{title}\".\n"
)
match = re.search(r"\n#{2,3} ", text[start:])
if match:
    at = start + match.start()
    text = text[:at] + record + "\n" + text[at:]
else:
    text = text.rstrip("\n") + "\n\n" + record
open(path, "w").write(text)
PY
}

normalize_manifests() {
  local work="$1" manifest committed
  for manifest in .decapod/managed/.manifest.json .decapod/managed/specs/.manifest.json; do
    if git -C "$work" cat-file -e "HEAD:$manifest" 2>/dev/null &&
      [[ -f "$work/$manifest" ]]; then
      committed="$(
        git -C "$work" show "HEAD:$manifest" |
          sed -n 's/.*"generated_at": "\([^"]*\)".*/\1/p' | head -1
      )"
      if [[ -n "$committed" ]]; then
        sed -i.bak "s/\"generated_at\": \"[^\"]*\"/\"generated_at\": \"${committed}\"/" \
          "$work/$manifest"
        rm -f "$work/$manifest.bak"
      fi
    fi
  done
}

no_drift() {
  local work="$1"
  normalize_manifests "$work"
  git -C "$work" diff --quiet -- . ':!.decapod/governance/' ':!.decapod/governance.json'
}

validate() {
  local work="$1" base="$2"
  (
    cd "$work"
    GITHUB_ACTIONS=true CI=true DECAPOD_VALIDATE_SKIP_GIT_GATES=1 \
      CHANGE_EVENT=pull_request CHANGE_BASE="$base" \
      CHANGE_HEAD="$(git rev-parse HEAD)" \
      decapod validate --refresh-specs
  )
}

sync_with_base() {
  local work="$1" base_ref="$2" file
  local -a conflicts=()
  if git -C "$work" merge-base --is-ancestor "$base_ref" HEAD; then
    return 0
  fi
  if git -C "$work" merge --no-ff --no-edit "$base_ref" >/dev/null 2>&1; then
    return 0
  fi
  mapfile -d '' conflicts < <(
    git -C "$work" diff --name-only --diff-filter=U -z
  )
  if (( ${#conflicts[@]} == 0 )); then
    return 1
  fi
  for file in "${conflicts[@]}"; do
    if [[ "$file" != .decapod/managed/* ]]; then
      git -C "$work" merge --abort >/dev/null 2>&1 || true
      return 1
    fi
  done
  for file in "${conflicts[@]}"; do
    git -C "$work" checkout --theirs -- "$file"
    git -C "$work" add -- "$file"
  done
  if [[ -n "$(git -C "$work" diff --name-only --diff-filter=U)" ]]; then
    git -C "$work" merge --abort >/dev/null 2>&1 || true
    return 1
  fi
  git -C "$work" commit -q --no-edit
  return 0
}

failed=0
total="$(jq 'length' "$pr_list")"
for ((i = 0; i < total; i++)); do
  pr="$(jq -c ".[$i]" "$pr_list")"
  number="$(jq -r '.number' <<<"$pr")"
  title="$(jq -r '.title' <<<"$pr")"
  branch="$(jq -r '.headRefName' <<<"$pr")"
  expected_head="$(jq -r '.headRefOid' <<<"$pr")"
  base_branch="$(jq -r '.baseRefName' <<<"$pr")"
  author="$(jq -r '.author.login' <<<"$pr")"

  if [[ "$author" != "app/dependabot" ]]; then
    echo "repair: skip PR #$number: author $author is not app/dependabot"
    continue
  fi
  if [[ "$base_branch" != "main" ]]; then
    echo "repair: skip PR #$number: base branch $base_branch is not main"
    continue
  fi
  if ! git check-ref-format --branch "$branch" >/dev/null 2>&1; then
    echo "repair: skip PR #$number: invalid branch name"
    continue
  fi

  allowed=1
  while IFS= read -r file; do
    [[ -z "$file" ]] && continue
    if ! is_allowed_file "$file"; then
      echo "repair: skip PR #$number: changed file $file is not allowed"
      allowed=0
      break
    fi
  done < <(jq -r '.files[].path' <<<"$pr")
  if (( allowed == 0 )); then
    continue
  fi

  work="$tmp_root/pr-$number"
  git init -q "$work"
  git -C "$work" remote add origin "https://github.com/$repo.git"
  if ! git -C "$work" fetch -q --no-tags origin \
    "+refs/heads/$base_branch:refs/remotes/origin/$base_branch" \
    "+refs/heads/$branch:refs/remotes/origin/pr-head"; then
    echo "repair: skip PR #$number: fetch failed"
    failed=1
    continue
  fi
  git -C "$work" checkout -q --detach refs/remotes/origin/pr-head
  head="$(git -C "$work" rev-parse HEAD)"
  if [[ "$head" != "$expected_head" ]]; then
    echo "repair: skip PR #$number: branch moved from $expected_head to $head"
    continue
  fi
  if ! merge_base="$(git -C "$work" merge-base "refs/remotes/origin/$base_branch" HEAD)"; then
    echo "repair: skip PR #$number: no merge base with $base_branch"
    continue
  fi

  changed=()
  while IFS= read -r -d '' file; do
    changed+=("$file")
  done < <(git -C "$work" diff --name-only -z "$merge_base" HEAD)
  if (( ${#changed[@]} == 0 )); then
    echo "repair: skip PR #$number: no dependency changes"
    continue
  fi
  allowed=1
  for file in "${changed[@]}"; do
    if ! is_allowed_file "$file"; then
      echo "repair: skip PR #$number: changed file $file is not allowed"
      allowed=0
      break
    fi
  done
  if (( allowed == 0 )); then
    continue
  fi

  base_ref="refs/remotes/origin/$base_branch"
  base_sha="$(git -C "$work" rev-parse "$base_ref")"
  prior_head="$head"
  if ! sync_with_base "$work" "$base_ref"; then
    echo "repair: skip PR #$number: cannot merge $base_branch cleanly" >&2
    failed=1
    continue
  fi
  merged=0
  if [[ "$(git -C "$work" rev-parse HEAD)" != "$prior_head" ]]; then
    merged=1
  fi
  if has_material_spec_change "$work" "$base_sha" HEAD; then
    if (( merged == 0 )); then
      echo "repair: skip PR #$number: branch already has an authored spec change"
      continue
    fi
    if ! validate "$work" "$base_sha"; then
      echo "repair: PR #$number: decapod validate failed after merge" >&2
      failed=1
      continue
    fi
    if [[ -n "$(git -C "$work" status --porcelain --untracked-files=no |
      grep -v '^.. \.decapod/managed/' || true)" ]]; then
      echo "repair: PR #$number: unexpected file changed during merge validate" >&2
      git -C "$work" status --short >&2
      failed=1
      continue
    fi
    if ! no_drift "$work"; then
      git -C "$work" add -A -- .decapod/managed
      git -C "$work" commit -q --amend --no-edit
      if ! validate "$work" "$base_sha"; then
        echo "repair: PR #$number: decapod validate failed after merge refresh" >&2
        failed=1
        continue
      fi
      if ! no_drift "$work"; then
        echo "repair: PR #$number: specs still drift after merge refresh" >&2
        failed=1
        continue
      fi
    fi
    if [[ -n "$(git -C "$work" status --porcelain --untracked-files=no)" ]]; then
      echo "repair: PR #$number: working tree is not clean before merge push" >&2
      failed=1
      continue
    fi
    if git -C "$work" push -q origin "HEAD:refs/heads/$branch"; then
      echo "repair: PR #$number: pushed sync commit $(git -C "$work" rev-parse HEAD)"
    else
      echo "repair: PR #$number: merge push failed" >&2
      failed=1
    fi
    continue
  fi

  changed=()
  while IFS= read -r -d '' file; do
    changed+=("$file")
  done < <(git -C "$work" diff --name-only -z "$base_sha" HEAD)
  dependency_files=()
  for file in "${changed[@]}"; do
    if [[ "$file" != .decapod/managed/* ]]; then
      dependency_files+=("$file")
    fi
  done
  if (( ${#dependency_files[@]} == 0 )); then
    echo "repair: skip PR #$number: no dependency changes after sync"
    continue
  fi

  today="$(date -u +%Y-%m-%d)"
  add_repair_record "$work/.decapod/managed/specs/OPERATIONS.md" \
    "$number" "$branch" "$title" "$today" "${dependency_files[@]}"
  git -C "$work" add -- .decapod/managed/specs/OPERATIONS.md
  git -C "$work" commit -q \
    -m "chore(ci): repair Decapod specs for Dependabot PR #$number" \
    -m "Record the dependency change in OPERATIONS.md and refresh the specs so Decapod Validate and Dagger pass. The dependency commits stay unchanged."

  if ! validate "$work" "$base_sha"; then
    echo "repair: PR #$number: decapod validate failed" >&2
    failed=1
    continue
  fi
  if [[ -n "$(git -C "$work" status --porcelain --untracked-files=no |
    grep -v '^.. \.decapod/managed/' || true)" ]]; then
    echo "repair: PR #$number: unexpected file changed during validate" >&2
    git -C "$work" status --short >&2
    failed=1
    continue
  fi
  if ! no_drift "$work"; then
    git -C "$work" add -A -- .decapod/managed
    git -C "$work" commit -q --amend --no-edit
    if ! validate "$work" "$base_sha"; then
      echo "repair: PR #$number: decapod validate failed after refresh commit" >&2
      failed=1
      continue
    fi
    if ! no_drift "$work"; then
      echo "repair: PR #$number: specs still drift after validate --refresh-specs" >&2
      git -C "$work" diff --stat >&2
      failed=1
      continue
    fi
  fi

  if [[ -n "$(git -C "$work" status --porcelain --untracked-files=no)" ]]; then
    echo "repair: PR #$number: working tree is not clean before push" >&2
    git -C "$work" status --short >&2
    failed=1
    continue
  fi

  if git -C "$work" push -q origin "HEAD:refs/heads/$branch"; then
    echo "repair: PR #$number: pushed repair commit $(git -C "$work" rev-parse HEAD)"
  else
    echo "repair: PR #$number: push failed" >&2
    failed=1
  fi
done

exit "$failed"
