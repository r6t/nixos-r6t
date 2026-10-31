"""Connected bridge exceptions preserve ownership and never add default fallbacks."""

# pylint: disable=missing-class-docstring,missing-function-docstring
import json
import unittest
from types import SimpleNamespace
from unittest.mock import Mock

import egress_guard


def runner(ipv4=(), ipv6=()):
    def command(args, **_kwargs):
        return SimpleNamespace(stdout=json.dumps(ipv4 if args[1] == "-4" else ipv6))

    return Mock(side_effect=command)


def owned(network="172.17.0.0", length=16, **extra):
    return {
        "priority": 5100,
        "protocol": "195",
        "dst": network,
        "dstlen": length,
        "table": "main",
        "suppress_prefixlen": 0,
        **extra,
    }


class LocalRouteTest(unittest.TestCase):
    def test_invalid_or_default_prefix_never_mutates_rules(self):
        for prefix in ("0.0.0.0/0", "::/0", "172.17.0.1/16", "bad"):
            run = runner()
            with self.assertRaises(ValueError):
                egress_guard.local_routes([prefix], run_command=run)
            run.assert_not_called()

    def test_repeated_reconciliation_does_not_churn_an_existing_rule(self):
        run = runner(ipv4=[owned()])
        result = egress_guard.local_routes(["172.17.0.0/16"], run_command=run)
        self.assertEqual((result["added"], result["removed"]), (0, 0))
        self.assertTrue(all("show" in call.args[0] for call in run.call_args_list))

    def test_stale_owned_rule_removed_but_foreign_rules_preserved(self):
        run = runner(ipv4=[owned(), owned(protocol="194"), owned(priority=5101)])
        result = egress_guard.local_routes([], run_command=run)
        self.assertEqual(result["removed"], 1)
        deletes = [call.args[0] for call in run.call_args_list if "del" in call.args[0]]
        self.assertEqual(len(deletes), 1)
        self.assertIn("195", deletes[0])
        self.assertIn("5100", deletes[0])

    def test_both_address_families_suppress_main_table_defaults(self):
        run = runner()
        result = egress_guard.local_routes(
            ["172.17.0.0/16", "fd23:4::/64"], run_command=run
        )
        adds = [call.args[0] for call in run.call_args_list if "add" in call.args[0]]
        self.assertEqual(result["added"], 2)
        self.assertEqual({args[1] for args in adds}, {"-4", "-6"})
        for args in adds:
            self.assertEqual(args[-2:], ["suppress_prefixlength", "0"])

    def test_conflicting_reserved_policy_is_not_silently_overwritten(self):
        run = runner(ipv4=[owned(table="52")])
        with self.assertRaises(RuntimeError):
            egress_guard.local_routes(["172.17.0.0/16"], run_command=run)
        self.assertFalse(
            any(
                "add" in call.args[0] or "del" in call.args[0]
                for call in run.call_args_list
            )
        )


class DnsServerRouteTest(unittest.TestCase):
    def test_tunneled_dns_host_route_uses_the_reserved_rule(self):
        run = runner()
        result = egress_guard.local_routes(
            [], dns_servers=["100.64.0.19"], run_command=run
        )
        self.assertEqual(result["added"], 1)
        adds = [call.args[0] for call in run.call_args_list if "add" in call.args[0]]
        self.assertEqual(adds[0][1], "-4")
        self.assertIn("100.64.0.19/32", adds[0])
        self.assertEqual(adds[0][-2:], ["suppress_prefixlength", "0"])

    def test_dns_and_local_networks_reconcile_under_one_owner(self):
        run = runner(ipv4=[owned()])
        result = egress_guard.local_routes(
            ["172.17.0.0/16"], dns_servers=["100.64.0.19"], run_command=run
        )
        self.assertEqual((result["added"], result["removed"]), (1, 0))

    def test_stale_dns_rule_removed_when_configuration_drops_it(self):
        run = runner(ipv4=[owned(network="100.64.0.19", length=32)])
        result = egress_guard.local_routes([], run_command=run)
        self.assertEqual(result["removed"], 1)

    def test_invalid_dns_server_never_mutates_rules(self):
        run = runner()
        with self.assertRaises(ValueError):
            egress_guard.local_routes(
                [], dns_servers=["100.64.0.19/32", "not-an-address"], run_command=run
            )
        run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
