"""Tmpfiles rules must create the /srv skeleton without mutating live data.

Export paths and bind targets overlay user-owned directories (for example the
pinchflat media dir behind the YouTube export). An un-prefixed "d" rule chowns
existing directories on every switch-time tmpfiles resetup, so all three rule
groups must use the create-only ":" prefixes.
"""

# pylint: disable=missing-class-docstring,missing-function-docstring

import json
import os
import subprocess
import unittest
from pathlib import Path

NIXPKGS_PATH = os.environ.get("NIXPKGS_PATH")

MODULE = Path(__file__).resolve().parent / "default.nix"


@unittest.skipUnless(NIXPKGS_PATH, "set NIXPKGS_PATH for nfs module evaluation")
class NfsTmpfilesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        expression = """
          let
            pkgs = import __NIXPKGS__ { system = builtins.currentSystem; };
            inherit (pkgs) lib;
            e = import __NIXPKGS__/nixos/lib/eval-config.nix {
              system = builtins.currentSystem;
              modules = [
                __NFS_MODULE__
                ({ lib, ... }: {
                  mine.nfs = {
                    exports = {
                      Root = { path = "/srv/nfs"; fsid = 0; };
                      YouTube = {
                        path = "/srv/nfs/mnt/thunderbay/8TB-D/storage/plex/youtube";
                        sourcePath = "/mnt/thunderbay/8TB-D/storage/plex/youtube";
                        fsid = 2;
                        mountPointGuard = "/mnt/thunderbay/8TB-D";
                      };
                    };
                    mounts.media = {
                      device = "crown:/mnt/thunderbay/8TB-D/storage/plex/youtube";
                      mountPoint = "/mnt/thunderbay/8TB-D/storage/plex/youtube";
                    };
                  };
                })
              ];
            };
            in e.config.systemd.tmpfiles.rules
        """
        expression = expression.replace("__NIXPKGS__", NIXPKGS_PATH).replace(
            "__NFS_MODULE__", str(MODULE)
        )
        result = subprocess.run(
            ["nix-instantiate", "--eval", "--strict", "--json", "--expr", expression],
            check=True,
            capture_output=True,
            text=True,
            timeout=120,
        )
        cls.rules = json.loads(result.stdout)

    def test_rules_are_create_only(self):
        ours = [
            rule
            for rule in self.rules
            if "/srv/nfs" in rule
            or rule.startswith("d /mnt/thunderbay/8TB-D/storage/plex/youtube")
        ]
        self.assertTrue(ours)
        for rule in ours:
            self.assertIn(":0755 :root :root", rule, rule)
            self.assertNotIn(" 0755 root root ", rule, rule)

    def test_export_bind_target_and_client_mountpoint_are_declared(self):
        expected = [
            # export path
            "d /srv/nfs :0755 :root :root -",
            # export bind target
            "d /srv/nfs/mnt/thunderbay/8TB-D/storage/plex/youtube :0755 :root :root -",
            # client mountpoint
            "d /mnt/thunderbay/8TB-D/storage/plex/youtube :0755 :root :root -",
        ]
        for rule in expected:
            self.assertIn(rule, self.rules)


if __name__ == "__main__":
    unittest.main()
