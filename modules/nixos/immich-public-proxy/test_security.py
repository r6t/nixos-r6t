"""Security contracts for runtime credentials and tailnet address authorization."""

# pylint: disable=missing-class-docstring,missing-function-docstring

import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from prepare_gateway import read_tokens
from tailscale import peer_firewall
from tailscale.peer_firewall import peer_addresses, rules


class SharingSecurityTest(unittest.TestCase):
    def status(self, **changes):
        peer = {
            "DNSName": "proxy.example.ts.net.",
            "Tags": ["tag:photo-proxy"],
            "TailscaleIPs": ["100.64.1.2", "fd7a:115c:a1e0::1234"],
        }
        peer.update(changes)
        return {
            "BackendState": "Running",
            "CurrentTailnet": {"MagicDNSSuffix": "example.ts.net"},
            "Peer": {"node": peer},
        }

    def test_exact_tagged_canonical_peer_is_authorized(self):
        self.assertEqual(
            peer_addresses(self.status(), "proxy", "tag:photo-proxy"),
            (["100.64.1.2"], ["fd7a:115c:a1e0::1234"]),
        )

    def test_suffix_collision_wrong_tailnet_or_missing_tag_is_denied(self):
        cases = [
            {"DNSName": "proxy-1.example.ts.net."},
            {"DNSName": "proxy.other.ts.net."},
            {"Tags": []},
            {"Expired": True},
        ]
        for changes in cases:
            with self.subTest(changes=changes):
                self.assertEqual(
                    peer_addresses(self.status(**changes), "proxy", "tag:photo-proxy"),
                    ([], []),
                )

    def test_duplicate_registration_and_logged_out_daemon_fail_closed(self):
        status = self.status()
        status["Peer"]["duplicate"] = status["Peer"]["node"].copy()
        self.assertEqual(peer_addresses(status, "proxy"), ([], []))
        status["BackendState"] = "NeedsLogin"
        self.assertEqual(peer_addresses(status, "proxy"), ([], []))

    def test_non_tailnet_addresses_cannot_enter_firewall(self):
        for address in ("127.0.0.1", "192.168.1.1", "::1", "2001:db8::1"):
            with self.subTest(address=address), self.assertRaises(ValueError):
                peer_addresses(self.status(TailscaleIPs=[address]), "proxy")

    def test_unexpected_daemon_schema_still_clears_permissions(self):
        for payload in ("null", "[]", '{"BackendState":"Running","CurrentTailnet":[]}'):
            with (
                self.subTest(payload=payload),
                patch(
                    "sys.argv",
                    ["peer-firewall", "--peer", "proxy", "--table", "sharing"],
                ),
                patch.object(peer_firewall.subprocess, "run") as command,
            ):
                command.return_value.stdout = payload
                peer_firewall.main()
                self.assertEqual(
                    command.call_args.kwargs["input"], rules("sharing", ([], []))
                )

    def test_transactions_clear_both_address_families_on_loss(self):
        self.assertEqual(
            rules("share_backend", ([], [])),
            "flush set inet share_backend peer4\nflush set inet share_backend peer6\n",
        )
        transaction = rules("share_backend", (["100.64.1.2"], ["fd7a:115c:a1e0::1"]))
        self.assertEqual(transaction.count("add element"), 2)
        self.assertNotIn("flush ruleset", transaction)
        with self.assertRaises(ValueError):
            rules("bad; flush ruleset", ([], []))
        with self.assertRaises(ValueError):
            rules("share_backend", (["100.64.1.2; flush ruleset"], []))
        with self.assertRaises(ValueError):
            rules("share_backend", (["::1"], []))

    def test_rotation_accepts_two_tokens_but_rejects_nginx_injection(self):
        first, second = "a" * 64, "b" * 64
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "tokens"
            path.write_text(f"{first}\n{second}\n", encoding="ascii")
            self.assertEqual(read_tokens(path), [first, second])
            for invalid in (
                "",
                "x" * 64,
                f"{first}\n{first}\n",
                f"{first}\n{second}\n{'c' * 64}\n",
                f'{first}"; default 1;\n',
            ):
                path.write_text(invalid, encoding="ascii")
                with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                    read_tokens(path)


if __name__ == "__main__":
    unittest.main()
