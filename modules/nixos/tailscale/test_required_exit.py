"""Exit identity churn must recover without direct fallback or loose name matching."""

# pylint: disable=missing-class-docstring,missing-function-docstring
import unittest
from unittest.mock import Mock, patch

import required_exit


def state(node_id="new-id", selected="old-id", name="vpn-one", online=True):
    return {
        "BackendState": "Running",
        "ExitNodeStatus": {"ID": selected, "Online": True},
        "Peer": {
            "key": {
                "ID": node_id,
                "DNSName": f"{name}.example.ts.net.",
                "TailscaleIPs": ["100.64.0.2"],
                "Online": online,
                "ExitNodeOption": True,
            }
        },
    }


class RequiredExitTest(unittest.TestCase):
    def test_ephemeral_replacement_reselects_numeric_address(self):
        run = Mock()
        peer = required_exit.select_exit("vpn-one", state(), run)
        self.assertEqual(peer["id"], "new-id")
        self.assertIn("--exit-node=100.64.0.2", run.call_args.args[0])
        self.assertIn("--exit-node-allow-lan-access=false", run.call_args.args[0])

    def test_missing_canonical_exit_never_clears_selection(self):
        run = Mock()
        with self.assertRaises(RuntimeError):
            required_exit.select_exit("vpn-one", state(name="vpn-one-1"), run)
        run.assert_not_called()

    def test_offline_or_unapproved_exit_is_not_ready(self):
        offline = state(online=False)
        unapproved = state()
        unapproved["Peer"]["key"]["ExitNodeOption"] = False
        for document in (offline, unapproved):
            with self.assertRaises(RuntimeError):
                required_exit.exit_peer(document, "vpn-one")

    def test_same_identity_does_not_churn_preferences(self):
        run = Mock()
        required_exit.select_exit("vpn-one", state(selected="new-id"), run)
        run.assert_not_called()

    def test_success_requires_backend_confirmation(self):
        with (
            patch.object(required_exit, "read_status", side_effect=[state(), state()]),
            patch.object(required_exit.subprocess, "run"),
        ):
            with self.assertRaises(RuntimeError):
                required_exit.reconcile("vpn-one")

    def test_success_confirms_the_replacement_identity(self):
        with (
            patch.object(
                required_exit,
                "read_status",
                side_effect=[state(), state(selected="new-id")],
            ),
            patch.object(required_exit.subprocess, "run"),
        ):
            self.assertEqual(required_exit.reconcile("vpn-one")["id"], "new-id")


if __name__ == "__main__":
    unittest.main()
