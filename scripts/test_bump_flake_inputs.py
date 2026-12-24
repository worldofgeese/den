#!/usr/bin/env python3
"""Tests for release-tag bumping in scripts/bump-flake-inputs.sh."""

from __future__ import annotations

import json
import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/bump-flake-inputs.sh"


def make_fake_gh(bin_dir: Path, responses: dict[str, tuple[int, str, str]]) -> None:
    """Install a stub `gh` binary that answers `gh api repos/<o>/<r>/releases/latest`."""
    gh_path = bin_dir / "gh"
    payload = json.dumps(responses)
    gh_path.write_text(
        f"""#!/usr/bin/env python3
import json, sys

responses = json.loads({payload!r})
args = sys.argv[1:]
if len(args) >= 2 and args[0] == "api":
    endpoint = args[1]
    if endpoint in responses:
        rc, out, err = responses[endpoint]
        if out:
            sys.stdout.write(out)
        if err:
            sys.stderr.write(err)
        sys.exit(rc)
sys.stderr.write(f"unexpected gh invocation: {{args}}\\n")
sys.exit(1)
"""
    )
    gh_path.chmod(gh_path.stat().st_mode | stat.S_IXUSR)


DECAPOD_ASSETS = [
    f"decapod-{arch}-{os_part}.tar.xz{ext}"
    for arch in ("x86_64", "aarch64")
    for os_part in ("unknown-linux-gnu", "apple-darwin")
    for ext in ("", ".sha256")
]


def decapod_release(tag, assets=DECAPOD_ASSETS, state="uploaded", draft=False, prerelease=False):
    return {
        "tag_name": tag,
        "draft": draft,
        "prerelease": prerelease,
        "assets": [{"name": name, "state": state} for name in assets],
    }


class BumpReleaseTagsTest(unittest.TestCase):
    def run_bump_tags(
        self, flake_text: str, responses: dict[str, tuple[int, str, str]]
    ) -> tuple[subprocess.CompletedProcess[str], str]:
        with tempfile.TemporaryDirectory(prefix="bump-tags-test-") as tmp:
            tmp_path = Path(tmp)
            bin_dir = tmp_path / "bin"
            bin_dir.mkdir()
            make_fake_gh(bin_dir, responses)
            flake = tmp_path / "flake.nix"
            flake.write_text(flake_text)
            env = os.environ.copy()
            env["PATH"] = f"{bin_dir}:{env.get('PATH', '')}"
            proc = subprocess.run(
                ["bash", str(SCRIPT), "--bump-tags-only", str(flake)],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            return proc, flake.read_text()

    def test_bumps_newer_release_tags_and_preserves_other_inputs(self) -> None:
        flake_in = """\
{
  inputs = {
    # Commented URL must stay untouched: "github:DecapodLabs/decapod/v0.164.0"
    decapod.url = "github:DecapodLabs/decapod/v0.164.0"; # trailing comment
    pr-reviewer = {
      url = "github:worldofgeese/pr-reviewer/v0.2.8";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    neomacs.url = "github:eval-exec/neomacs/v0.0.21";
    tag-only.url = "github:org/tag-only/1.2.0";
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nixpkgs-nod.url = "github:NixOS/nixpkgs/5d874ac46894c896119bce68e758e9e80bdb28f1";
    nix-on-droid.url = "github:nix-community/nix-on-droid/release-24.05";
    rex.url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
  };
}
"""
        responses = {
            "repos/DecapodLabs/decapod/releases?per_page=30": (
                0,
                json.dumps([decapod_release("v0.182.9"), decapod_release("v0.182.8")]),
                "",
            ),
            "repos/worldofgeese/pr-reviewer/releases/latest": (0, "v0.2.9\n", ""),
            "repos/eval-exec/neomacs/releases/latest": (0, "v0.0.22\n", ""),
            "repos/org/tag-only/releases/latest": (1, "", "gh: Not Found (HTTP 404)\n"),
            "repos/org/tag-only/tags": (0, "nightly\nv1.3.0\n1.2.5\n", ""),
        }
        proc, flake_out = self.run_bump_tags(flake_in, responses)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn('# Commented URL must stay untouched: "github:DecapodLabs/decapod/v0.164.0"', flake_out)
        self.assertIn('decapod.url = "github:DecapodLabs/decapod/v0.182.9"; # trailing comment', flake_out)
        self.assertIn('url = "github:worldofgeese/pr-reviewer/v0.2.9";', flake_out)
        self.assertIn('neomacs.url = "github:eval-exec/neomacs/v0.0.22";', flake_out)
        self.assertIn('tag-only.url = "github:org/tag-only/v1.3.0";', flake_out)
        self.assertIn('nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";', flake_out)
        self.assertIn('nixpkgs-nod.url = "github:NixOS/nixpkgs/5d874ac46894c896119bce68e758e9e80bdb28f1";', flake_out)
        self.assertIn('nix-on-droid.url = "github:nix-community/nix-on-droid/release-24.05";', flake_out)
        self.assertIn('rex.url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";', flake_out)
        self.assertIn("bump: worldofgeese/pr-reviewer v0.2.8 -> v0.2.9", proc.stdout)
        self.assertIn("bump: org/tag-only 1.2.0 -> v1.3.0", proc.stdout)

    def test_never_downgrades_or_applies_invalid_or_failed_tags(self) -> None:
        flake_in = """\
{
  inputs = {
    newer-local.url = "github:org/newer/v2.0.0";
    bad-tag.url = "github:org/bad/v1.0.0";
    api-fail.url = "github:org/fail/v1.0.0";
    same.url = "github:org/same/v1.2.3";
    padded-same.url = "github:org/padded/v0.164";
    mixed-prefix-same.url = "github:org/mixed/1.2.3";
  };
}
"""
        responses = {
            "repos/org/newer/releases/latest": (0, "v1.9.9\n", ""),
            "repos/org/bad/releases/latest": (0, "nightly-2026\n", ""),
            "repos/org/fail/releases/latest": (1, "", "gh: Not Found (HTTP 404)\n"),
            "repos/org/fail/tags": (1, "", "gh: Not Found (HTTP 404)\n"),
            "repos/org/same/releases/latest": (0, "v1.2.3\n", ""),
            "repos/org/padded/releases/latest": (0, "v0.164.0\n", ""),
            "repos/org/mixed/releases/latest": (0, "v1.2.3\n", ""),
        }
        proc, flake_out = self.run_bump_tags(flake_in, responses)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(flake_out, flake_in)
        self.assertIn("ignoring non-version release tag", proc.stderr)
        self.assertIn("could not fetch latest release for org/fail", proc.stderr)


    def run_decapod(self, releases):
        flake_in = 'decapod.url = "github:DecapodLabs/decapod/v0.200.0";\n'
        responses = {
            "repos/DecapodLabs/decapod/releases?per_page=30": (0, json.dumps(releases), ""),
            "repos/DecapodLabs/decapod/releases/latest": (0, "v0.201.1\n", ""),
        }
        return self.run_bump_tags(flake_in, responses)

    def test_decapod_skips_releases_without_every_installer_asset(self) -> None:
        releases = [
            decapod_release("v0.203.0", draft=True),
            decapod_release("v0.202.1", prerelease=True),
            decapod_release("v0.202.0", state="starter"),
            # Mid-upload: the Linux tarball is there, its checksum is not.
            decapod_release("v0.201.2", assets=[a for a in DECAPOD_ASSETS if a != "decapod-x86_64-unknown-linux-gnu.tar.xz.sha256"]),
            decapod_release("v0.201.1", assets=[]),
            decapod_release("v0.201.0"),
            decapod_release("v0.200.0"),
        ]
        proc, flake_out = self.run_decapod(releases)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(flake_out, 'decapod.url = "github:DecapodLabs/decapod/v0.201.0";\n')

    def test_decapod_stays_when_no_release_has_installer_assets(self) -> None:
        proc, flake_out = self.run_decapod([decapod_release("v0.201.1", assets=[])])
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(flake_out, 'decapod.url = "github:DecapodLabs/decapod/v0.200.0";\n')
        self.assertIn("no release of DecapodLabs/decapod has all installer assets yet", proc.stderr)


class NormalizeManifestsTest(unittest.TestCase):
    def _init_repo(self, root: Path, manifest_rel: str | None) -> None:
        subprocess.run(["git", "init", "-q", "-b", "main"], cwd=root, check=True)
        subprocess.run(["git", "config", "user.name", "test"], cwd=root, check=True)
        subprocess.run(["git", "config", "user.email", "test@example.invalid"], cwd=root, check=True)
        if manifest_rel is not None:
            manifest = root / manifest_rel
            manifest.parent.mkdir(parents=True, exist_ok=True)
            manifest.write_text('{"generated_at": "1000Z", "decapod_release": "0.183.0"}\n')
        else:
            (root / "README.md").write_text("empty\n")
        subprocess.run(["git", "add", "-A"], cwd=root, check=True)
        subprocess.run(["git", "commit", "-q", "-m", "base"], cwd=root, check=True)

    def test_normalizes_v0183_and_legacy_manifest_paths_and_tolerates_missing(self) -> None:
        for manifest_rel in (
            ".decapod/managed/.manifest.json",
            ".decapod/managed/specs/.manifest.json",
            None,
        ):
            with self.subTest(manifest_rel=manifest_rel):
                with tempfile.TemporaryDirectory(prefix="bump-manifest-test-") as tmp:
                    root = Path(tmp)
                    self._init_repo(root, manifest_rel)
                    if manifest_rel is not None:
                        (root / manifest_rel).write_text(
                            '{"generated_at": "2000Z", "decapod_release": "0.183.0"}\n'
                        )
                    proc = subprocess.run(
                        ["bash", str(SCRIPT), "--normalize-manifests-only"],
                        cwd=root,
                        capture_output=True,
                        text=True,
                        check=False,
                    )
                    self.assertEqual(proc.returncode, 0, proc.stderr)
                    if manifest_rel is not None:
                        self.assertIn('"generated_at": "1000Z"', (root / manifest_rel).read_text())


if __name__ == "__main__":
    unittest.main()
