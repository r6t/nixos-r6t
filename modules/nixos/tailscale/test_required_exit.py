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

    def test_selected_exit_online_lag_does_not_block_readiness(self):
        document = state(selected="new-id")
        document["ExitNodeStatus"]["Online"] = False
        with (
            patch.object(
                required_exit, "read_status", side_effect=[document, document]
            ),
            patch.object(required_exit.subprocess, "run"),
        ):
            self.assertEqual(required_exit.reconcile("vpn-one")["id"], "new-id")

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

    def test_backup_exit_used_only_while_canonical_is_unavailable(self):
        canonical = {
            "ID": "canonical-id",
            "DNSName": "vpn-one.example.ts.net.",
            "TailscaleIPs": ["100.64.0.2"],
            "Online": True,
            "ExitNodeOption": True,
        }
        backup = {
            "ID": "backup-id",
            "DNSName": "vpn-two.example.ts.net.",
            "TailscaleIPs": ["100.64.0.3"],
            "Online": True,
            "ExitNodeOption": True,
        }

        def document(selected, include_canonical):
            peers = {"backup": backup}
            if include_canonical:
                peers["canonical"] = canonical
            return {
                "BackendState": "Running",
                "ExitNodeStatus": {"ID": selected, "Online": True},
                "Peer": peers,
            }

        with (
            patch.object(
                required_exit,
                "read_status",
                side_effect=[document("old", False), document("backup-id", False)],
            ),
            patch.object(required_exit.subprocess, "run") as run,
        ):
            result = required_exit.reconcile("vpn-one", "vpn-two")
        self.assertEqual(result["selected"], "vpn-two")
        self.assertIn("--exit-node=100.64.0.3", run.call_args.args[0])

    def test_canonical_exit_is_reselected_when_it_reappears(self):
        canonical = {
            "ID": "canonical-id",
            "DNSName": "vpn-one.example.ts.net.",
            "TailscaleIPs": ["100.64.0.2"],
            "Online": True,
            "ExitNodeOption": True,
        }
        backup = {
            "ID": "backup-id",
            "DNSName": "vpn-two.example.ts.net.",
            "TailscaleIPs": ["100.64.0.3"],
            "Online": True,
            "ExitNodeOption": True,
        }
        document = {
            "BackendState": "Running",
            "ExitNodeStatus": {"ID": "backup-id", "Online": True},
            "Peer": {"canonical": canonical, "backup": backup},
        }
        with (
            patch.object(
                required_exit, "read_status", side_effect=[document, document]
            ),
            patch.object(required_exit.subprocess, "run") as run,
        ):
            with self.assertRaises(RuntimeError):
                required_exit.reconcile("vpn-one", "vpn-two")
        self.assertIn("--exit-node=100.64.0.2", run.call_args.args[0])


def egress_config(dns=("100.64.0.19",), interface="tailscale0"):
    return {"tunneledDnsServers": list(dns), "tailnetInterface": interface}


class DnsRouteTest(unittest.TestCase):
    def test_tunneled_dns_pins_host_routes_to_the_selected_exit(self):
        run = Mock()
        peer = {
            "id": "exit-id",
            "ip": "100.64.0.2",
            "ips": ["100.64.0.2"],
            "name": "vpn-one",
        }
        required_exit.apply_dns_routes(egress_config(), peer, run)
        self.assertEqual(
            run.call_args.args[0],
            [
                "ip",
                "-4",
                "route",
                "replace",
                "100.64.0.19/32",
                "via",
                "100.64.0.2",
                "dev",
                "tailscale0",
                "table",
                "main",
            ],
        )

    def test_no_servers_declared_is_a_noop(self):
        run = Mock()
        required_exit.apply_dns_routes(egress_config(dns=()), {"ip": "100.64.0.2"}, run)
        run.assert_not_called()

    def test_missing_address_family_fails_closed(self):
        run = Mock()
        peer = {"id": "exit-id", "ip": "100.64.0.2", "ips": ["100.64.0.2"]}
        with self.assertRaises(RuntimeError):
            required_exit.apply_dns_routes(
                egress_config(dns=("fd7a:115c:a1e0::53",)), peer, run
            )
        run.assert_not_called()

    def test_exit_peer_exposes_all_tailnet_addresses(self):
        document = state()
        document["Peer"]["key"]["TailscaleIPs"] = [
            "100.64.0.2",
            "fd7a:115c:a1e0::d829:be29",
        ]
        peer = required_exit.exit_peer(document, "vpn-one")
        self.assertEqual(peer["ips"], ["100.64.0.2", "fd7a:115c:a1e0::d829:be29"])


if __name__ == "__main__":
    unittest.main()
