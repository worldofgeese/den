#!/usr/bin/env python3
"""Check update ownership in the workstation Topgrade configuration."""

import json
import os
from pathlib import Path
import shlex
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[1]
EXPRESSION = """
let
  workstation = import (builtins.toPath (builtins.getEnv "WORKSTATION_MODULE")) {
    den = {};
    inputs = {};
  };
  settings = (workstation.den.aspects.workstation.homeManager { config = {}; pkgs = {}; lib = {}; })
    .programs.topgrade.settings;
in {
  disabled = settings.misc.disable;
  guixSystem = settings.pre_commands."1. Deploy Guix System";
  hasPluginUpdater = settings.commands ? "Hyprland plugins";
  hasGitHubSkillsUpdater = settings.commands ? "GitHub CLI managed skills";
  hasClaudePluginUpdater = settings.commands ? "Claude Code plugins";
  autoEmptyTrash = settings.post_commands ? "Empty Trash";
  autoPrunePodman = settings.post_commands ? "Prune Podman images";
  autoCollectNix = settings.post_commands ? "Garbage collect Nix";
  flatpakCleanup = settings.post_commands."Remove unused Flatpak runtimes";
  distrobox = settings.commands."Distrobox (arch)";
  allCommands =
    (builtins.attrValues (settings.pre_commands or {}))
    ++ (builtins.attrValues (settings.commands or {}))
    ++ (builtins.attrValues (settings.post_commands or {}));
}
"""

M02877_EXPRESSION = """
let
  lib = {
    hm.dag.entryAfter = _: x: x;
    getExe = _: "hm-app-signing";
    mkDefault = x: x;
    mkForce = x: x;
    mkIf = _: x: x;
    mkOrder = _: x: x;
    optionalString = _: s: s;
    concatStringsSep = sep: list: builtins.concatStringsSep sep list;
  };
  pkgs = {
    writeShellApplication = _: {};
    openssl = {};
    secretspec = {};
    coreutils = {};
    gawk = {};
    gnused = {};
    gnugrep = {};
    stdenv = { isDarwin = true; isLinux = false; };
  };
  config = {
    home = { homeDirectory = "/Users/dktaohan"; username = "dktaohan"; };
    xdg = { configHome = "/Users/dktaohan/.config"; dataHome = "/Users/dktaohan/.local/share"; };
  };
  mod = import (builtins.toPath (builtins.getEnv "M02877_MODULE")) {
    den = {};
  };
  topgrade = (mod.den.aspects.dktaohan.homeManager { inherit config pkgs lib; }).programs.topgrade.settings;
in {
  disabled = topgrade.misc.disable;
  skillsCommand = topgrade.commands.Skills;
  allCommands =
    (builtins.attrValues (topgrade.pre_commands or {}))
    ++ (builtins.attrValues (topgrade.commands or {}))
    ++ (builtins.attrValues (topgrade.post_commands or {}));
}
"""


class TopgradeConfigTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        env = os.environ | {"WORKSTATION_MODULE": str(ROOT / "modules/workstation.nix")}
        result = subprocess.run(
            ["nix", "eval", "--extra-experimental-features", "nix-command",
             "--impure", "--json", "--expr", EXPRESSION],
            check=True,
            capture_output=True,
            text=True,
            env=env,
        )
        cls.settings = json.loads(result.stdout)

    def test_tailscale_updates_through_guix_system(self):
        self.assertIn("tailscale", self.settings["disabled"])
        self.assertIn(
            "just guix-pull-system && just deploy-mahakala-system",
            self.settings["guixSystem"],
        )

    def test_plugin_updater_replaces_the_unconditional_step(self):
        self.assertIn("hyprpm", self.settings["disabled"])
        self.assertTrue(self.settings["hasPluginUpdater"])

    def test_github_skills_updater_replaces_the_unscoped_step(self):
        self.assertIn("github_cli_skills", self.settings["disabled"])
        self.assertTrue(self.settings["hasGitHubSkillsUpdater"])

    def test_claude_plugin_updater_replaces_the_hooked_step(self):
        self.assertIn("claude_code_plugins", self.settings["disabled"])
        self.assertTrue(self.settings["hasClaudePluginUpdater"])

    def test_updates_do_not_automatically_purge_trash(self):
        self.assertFalse(self.settings["autoEmptyTrash"])

    def test_updates_do_not_prune_other_workloads_images(self):
        self.assertFalse(self.settings["autoPrunePodman"])

    def test_updates_do_not_collect_the_shared_nix_store(self):
        self.assertFalse(self.settings["autoCollectNix"])

    def test_flatpak_cleanup_is_limited_to_the_user_installation(self):
        self.assertEqual(
            shlex.split(self.settings["flatpakCleanup"]),
            ["flatpak", "uninstall", "--user", "--unused", "-y"],
        )

    def test_distrobox_hooks_are_adapted_before_the_upgrade(self):
        hooks, upgrade = self.settings["distrobox"].split(" && ")
        self.assertRegex(hooks, r"^distrobox enter arch -- sudo bash -s < /nix/store/\S+-topgrade-arch-distrobox-hooks\.sh$")
        self.assertEqual(upgrade, "distrobox-upgrade arch")

    def test_all_workstation_commands_pass_bash_syntax_check(self):
        for cmd in self.settings["allCommands"]:
            result = subprocess.run(["bash", "-n", "-c", cmd], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, f"bash -n failed for {cmd!r}: {result.stderr}")


class M02877TopgradeConfigTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        env = os.environ | {"M02877_MODULE": str(ROOT / "modules/M-02877/dktaohan.nix")}
        result = subprocess.run(
            ["nix", "eval", "--extra-experimental-features", "nix-command",
             "--impure", "--json", "--expr", M02877_EXPRESSION],
            check=True,
            capture_output=True,
            text=True,
            env=env,
        )
        cls.settings = json.loads(result.stdout)

    def test_skills_step_is_disabled_and_replaced_by_custom_command(self):
        self.assertIn("skills", self.settings["disabled"])
        self.assertIn("skills update --global --yes", self.settings["skillsCommand"])

    def test_all_m02877_commands_pass_bash_syntax_check(self):
        for cmd in self.settings["allCommands"]:
            result = subprocess.run(["bash", "-n", "-c", cmd], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, f"bash -n failed for {cmd!r}: {result.stderr}")

    def test_m02877_skills_command_strips_only_indexed_git_config_overrides(self):
        import stat
        import tempfile

        with tempfile.TemporaryDirectory(prefix="m02877-skills-cmd-") as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            npx_stub = bin_dir / "npx"
            npx_stub.write_text(
                "#!/usr/bin/env python3\n"
                "import json, os, sys\n"
                "print(json.dumps({\n"
                "    'argv': sys.argv[1:],\n"
                "    'git_config': {k: v for k, v in os.environ.items() if k.startswith('GIT_CONFIG')},\n"
                "}))\n"
            )
            npx_stub.chmod(npx_stub.stat().st_mode | stat.S_IXUSR)
            env = {
                "PATH": f"{bin_dir}:{os.environ.get('PATH', '')}",
                "GIT_CONFIG_COUNT": "2",
                "GIT_CONFIG_KEY_0": "core.fsmonitor",
                "GIT_CONFIG_VALUE_0": "false",
                "GIT_CONFIG_KEY_1": "safe.bareRepository",
                "GIT_CONFIG_VALUE_1": "explicit",
                "GIT_CONFIG_GLOBAL": "/tmp/custom-gitconfig",
                "GIT_CONFIG_NOSYSTEM": "1",
            }
            proc = subprocess.run(
                ["bash", "-c", self.settings["skillsCommand"]],
                env=env,
                capture_output=True,
                text=True,
                check=True,
            )
            payload = json.loads(proc.stdout)
            self.assertEqual(payload["argv"], ["--yes", "skills", "update", "--global", "--yes"])
            self.assertEqual(
                payload["git_config"],
                {
                    "GIT_CONFIG_GLOBAL": "/tmp/custom-gitconfig",
                    "GIT_CONFIG_NOSYSTEM": "1",
                },
            )


if __name__ == "__main__":
    unittest.main()
