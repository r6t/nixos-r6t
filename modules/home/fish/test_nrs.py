"""Execute the generated nrs function with Git/rebuild commands kept at the boundary."""

# pylint: disable=missing-class-docstring,missing-function-docstring

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from urllib.parse import quote

MODULE = Path(__file__).with_name("config.nix")
FISH = shutil.which("fish")
NIX = shutil.which("nix-instantiate")
REVISION = "a" * 40

FAKE_COMMAND = """import json, os, pathlib, sys
name = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
with open(os.environ["NRS_LOG"], "a", encoding="utf-8") as log:
    log.write(json.dumps([name, *args]) + "\\n")
if name == "hostname":
    print("test-host")
elif name == "git":
    if os.environ.get("NRS_BAD_GIT"):
        sys.exit(1)
    path, command = args[1], args[2:]
    if command == ["rev-parse", "--show-toplevel"]:
        print(str(pathlib.Path(path).parent) if os.environ.get("NRS_SUBDIR") else path)
    elif command == ["rev-parse", "--verify", "HEAD"]:
        if os.environ.get("NRS_NO_HEAD"):
            sys.exit(1)
        print("a" * 40)
    elif command == ["cat-file", "-e", "a" * 40 + ":flake.nix"]:
        sys.exit(1 if os.environ.get("NRS_NO_COMMITTED_FLAKE") else 0)
    else:
        sys.exit("Unexpected Git command: " + repr(args))
elif name == "sudo":
    sys.exit(int(os.environ.get("NRS_REBUILD_STATUS", "0")))
else:
    sys.exit("Unexpected external command: " + name)
"""


@unittest.skipUnless(FISH and NIX, "fish and nix-instantiate are required")
class NrsTest(unittest.TestCase):
    def setUp(self):
        temporary = self.enterContext(
            tempfile.TemporaryDirectory()  # pylint: disable=consider-using-with
        )
        self.root = Path(temporary)
        self.private = self.root / "private repo"
        self.public = self.root / "public repo's code = current"
        command_bin = self.root / "bin"
        self.log = self.root / "commands.jsonl"
        command_bin.mkdir()
        for repo in [self.private, self.public]:
            repo.mkdir()
            (repo / "flake.nix").write_text("{}\n", encoding="utf-8")
            (repo / "flake.lock").write_text("unchanged lock\n", encoding="utf-8")
        for name in ["git", "hostname", "sudo", "nix", "nixos-rebuild"]:
            command = command_bin / name
            command.write_text(f"#!{sys.executable}\n{FAKE_COMMAND}", encoding="utf-8")
            command.chmod(0o755)
        self.env = dict(
            os.environ,
            PATH=f"{command_bin}:{os.environ['PATH']}",
            NRS_LOG=str(self.log),
        )
        self.definition = self.root / "nrs.fish"
        self.runner = self.root / "run.fish"
        self.runner.write_text(
            'source "$NRS_DEFINITION"\nnrs $argv\n', encoding="utf-8"
        )
        self.env["NRS_DEFINITION"] = str(self.definition)
        self.render({"nixos-r6t": str(self.public)})

    def render(self, inputs):
        settings = {
            "flakePath": str(self.private),
            "workingTreeInputs": inputs,
            "updateInputsBeforeRebuild": [],
        }
        # Only string/list helpers are needed: package configuration stays lazy.
        expression = r"""
          let
            lib = {
              optionalAttrs = condition: attrs: if condition then attrs else {};
              concatStringsSep = builtins.concatStringsSep;
              mapAttrsToList = f: attrs: map (name: f name attrs.${name}) (builtins.attrNames attrs);
              escapeShellArg = s: "'" + builtins.replaceStrings [ "'" ] [ "'\"'\"'" ] s + "'";
            };
            host = import __MODULE__ {
              inherit lib;
              pkgs.stdenv.hostPlatform.isLinux = true;
              config.mine.home.fish = builtins.fromJSON __SETTINGS__;
              userConfig.username = "test";
            };
          in host.home-manager.users.test.programs.fish.functions.nrs.body
        """.replace("__MODULE__", str(MODULE)).replace(
            "__SETTINGS__", json.dumps(json.dumps(settings))
        )
        result = subprocess.run(
            [NIX, "--eval", "--strict", "--json", "--expr", expression],
            capture_output=True,
            text=True,
            check=True,
            timeout=30,
        )
        self.definition.write_text(
            "function nrs\n" + json.loads(result.stdout) + "\nend\n", encoding="utf-8"
        )
        subprocess.run(
            [FISH, "--no-execute", str(self.definition)], check=True, timeout=10
        )

    def run_nrs(self, *args, **env):
        result = subprocess.run(
            [FISH, "--no-config", str(self.runner), *args],
            env=dict(self.env, **env),
            capture_output=True,
            text=True,
            check=False,
            timeout=10,
        )
        calls = (
            [json.loads(line) for line in self.log.read_text().splitlines()]
            if self.log.exists()
            else []
        )
        for repo in [self.private, self.public]:
            self.assertEqual((repo / "flake.lock").read_text(), "unchanged lock\n")
        self.assertFalse(any(c[0] in {"nix", "nixos-rebuild"} for c in calls))
        return result, calls

    def selector(self, working=False):
        source = "git+file://" + quote(str(self.private), safe="/")
        return source + ("" if working else f"?rev={REVISION}") + "#test-host"

    def test_default_pins_private_head_without_refreshing_inputs(self):
        result, calls = self.run_nrs()
        self.assertEqual(result.returncode, 0, result.stderr)
        rebuild = next(c for c in calls if c[0] == "sudo")
        self.assertEqual(
            rebuild,
            [
                "sudo",
                "nixos-rebuild",
                "switch",
                "--flake",
                self.selector(),
                "--no-write-lock-file",
                "--no-update-lock-file",
            ],
        )
        self.assertTrue(any("cat-file" in c for c in calls))

    def test_committed_mode_does_not_need_a_working_flake_or_public_checkout(self):
        (self.private / "flake.nix").unlink()
        (self.public / "flake.nix").unlink()
        result, calls = self.run_nrs()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(any(c[0] == "sudo" for c in calls))

    def test_working_mode_overrides_the_public_checkout_without_a_revision(self):
        result, calls = self.run_nrs("--working-tree")
        self.assertEqual(result.returncode, 0, result.stderr)
        rebuild = next(c for c in calls if c[0] == "sudo")
        self.assertEqual(
            rebuild,
            [
                "sudo",
                "nixos-rebuild",
                "switch",
                "--flake",
                self.selector(working=True),
                "--no-write-lock-file",
                "--override-input",
                "nixos-r6t",
                "git+file://" + quote(str(self.public), safe="/"),
            ],
        )
        self.assertFalse(any("--verify" in c for c in calls))

    def test_short_working_tree_flag_matches_long_form(self):
        commands = []
        for flag in ["-w", "--working-tree"]:
            result, calls = self.run_nrs(flag)
            self.assertEqual(result.returncode, 0, result.stderr)
            commands.append([c for c in calls if c[0] == "sudo"][-1])
        self.assertEqual(commands[0], commands[1])

    def test_both_print_modes_never_invoke_sudo(self):
        for flags in [[], ["--working-tree"], ["-w"]]:
            with self.subTest(flags=flags):
                result, calls = self.run_nrs(*flags, "--print")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(self.selector(working=bool(flags)), result.stdout)
                self.assertFalse(any(c[0] == "sudo" for c in calls))

    def test_help_and_invalid_arguments_do_not_invoke_git_or_rebuild(self):
        for args, expected in [(["--help"], 0), (["--typo"], 2), (["unexpected"], 2)]:
            with self.subTest(args=args):
                result, calls = self.run_nrs(*args)
                self.assertEqual(result.returncode, expected)
                self.assertEqual(calls, [])

    def test_failed_git_checks_never_fall_back_to_working_code(self):
        for env in [
            "NRS_BAD_GIT",
            "NRS_NO_HEAD",
            "NRS_NO_COMMITTED_FLAKE",
            "NRS_SUBDIR",
        ]:
            with self.subTest(env=env):
                result, calls = self.run_nrs(**{env: "1"})
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(any(c[0] == "sudo" for c in calls))

    def test_missing_working_input_prevents_rebuild(self):
        (self.public / "flake.nix").unlink()
        result, calls = self.run_nrs("--working-tree")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("nixos-r6t", result.stderr)
        self.assertFalse(any(c[0] == "sudo" for c in calls))

    def test_missing_private_working_flake_prevents_rebuild(self):
        (self.private / "flake.nix").unlink()
        result, calls = self.run_nrs("--working-tree")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(c[0] == "sudo" for c in calls))

    def test_no_local_inputs_is_valid_for_standalone_public_flakes(self):
        self.render({})
        result, calls = self.run_nrs("--working-tree")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("--override-input", next(c for c in calls if c[0] == "sudo"))

    def test_rebuild_failure_is_returned_to_the_shell(self):
        result, _ = self.run_nrs(NRS_REBUILD_STATUS="42")
        self.assertEqual(result.returncode, 42)


if __name__ == "__main__":
    unittest.main()
