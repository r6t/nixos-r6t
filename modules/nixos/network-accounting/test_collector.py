"""Attribution and accounting regression cases, independent of live clients."""

# pylint: disable=missing-class-docstring,missing-function-docstring
# unittest.addCleanup owns the directory and open SQLite connections.
# pylint: disable=consider-using-with
import tempfile
import unittest
from pathlib import Path

from collector import Store, kernel_samples, leases, mac_address
from rules import rules

CONFIG = {
    "role": "router",
    "interval": 15,
    "maxKeys": 4096,
    "maxClients": 32,
    "historyDays": 180,
    "exportDays": 90,
    "knownClients": {},
    "addressAnnotations": {},
    "lanCidr": "10.23.0.0/24",
}
MAC_A = "02:00:00:00:00:01"
MAC_B = "02:00:00:00:00:02"


def snapshot(mac=MAC_A, value=128, handle=1, meter="lan_up", ip="10.23.0.2"):
    return {
        "boot_id": "boot",
        "nftables": [
            {"table": {"name": "test", "handle": handle}},
            {
                "set": {
                    "table": "test",
                    "name": meter,
                    "elem": [
                        {
                            "elem": {
                                "val": {"concat": [mac, ip]},
                                "counter": {"bytes": value, "packets": 1},
                            }
                        }
                    ],
                }
            },
        ],
    }


class AccountingTest(unittest.TestCase):
    def setUp(self):  # pylint: disable=consider-using-with
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.store = Store(Path(self.directory.name) / "state.sqlite", CONFIG, 1000)
        self.addCleanup(self.store.db.close)

    def values(self):
        return {
            row["client"]: row["value"]
            for row in self.store.db.execute("SELECT * FROM counters")
        }

    def test_lease_expiration_is_realtime_and_lease_does_not_imply_activity(self):
        rows = leases(
            {
                "DHCPServer": {
                    "Leases": [
                        {
                            "HardwareAddress": [2, 0, 0, 0, 0, 1],
                            "Address": [10, 23, 0, 2],
                            "Hostname": "Private\\032Laptop",
                            "ExpirationUSec": 1234,
                            "ExpirationRealtimeUSec": 2_000_000_000,
                        }
                    ]
                }
            },
            1000,
        )
        self.store.inventory(rows, [])
        client = self.store.db.execute("SELECT * FROM clients").fetchone()
        self.assertEqual(client["hostname"], "Private Laptop")
        self.assertEqual(client["expires"], 2000)
        self.assertEqual(client["activity"], 0)
        self.assertEqual(client["private_mac"], 1)

    def test_mac_at_packet_time_survives_ip_reassignment_between_polls(self):
        first = snapshot(value=100)
        self.store.traffic(first, {})
        self.store.now += 15
        second = snapshot(value=140)
        second["nftables"].append(snapshot(mac=MAC_B, value=70)["nftables"][1])
        self.store.traffic(second, {})
        self.assertEqual(sorted(self.values().values()), [70, 140])
        self.assertEqual(
            self.store.db.execute("SELECT count(*) FROM clients").fetchone()[0], 2
        )

    def test_restart_uses_durable_baseline_without_double_counting(self):
        self.store.traffic(snapshot(value=100), {})
        self.store.db.commit()
        other = Store(Path(self.directory.name) / "state.sqlite", CONFIG, 1015)
        self.addCleanup(other.db.close)
        other.traffic(snapshot(value=160), {})
        self.assertEqual(
            other.db.execute("SELECT value FROM counters").fetchone()[0], 160
        )

    def test_recreated_table_is_detected_even_when_new_counter_is_larger(self):
        self.store.traffic(snapshot(value=100), {})
        self.store.now += 15
        self.store.traffic(snapshot(value=150, handle=2), {})
        self.assertEqual(list(self.values().values()), [250])
        self.assertEqual(self.store.get("resets"), "1")

    def test_dns_uses_historical_binding_not_current_ip_owner(self):
        first = self.store.client(MAC_A, "lan", MAC_A)
        second = self.store.client(MAC_B, "lan", MAC_B)
        self.store.binding("10.23.0.2", first, "dhcp")
        self.store.now = 1015
        self.store.binding("10.23.0.2", first, "dhcp")
        self.store.now = 1030
        self.store.binding("10.23.0.2", second, "dhcp")
        self.assertEqual(self.store.resolve("10.23.0.2", 1010), first)
        self.assertEqual(self.store.resolve("10.23.0.2", 1020), "unattributed")
        self.store.now = 1045
        self.store.binding("10.23.0.2", second, "dhcp")
        self.store.dns_record(
            {
                "MESSAGE": "query[A] example.test from 10.23.0.2",
                "__REALTIME_TIMESTAMP": "1010000000",
            }
        )
        self.assertEqual(
            self.store.db.execute("SELECT client,value FROM counters").fetchone()[0],
            first,
        )

    def test_long_gap_does_not_extend_dns_identity_validity(self):
        client = self.store.client(MAC_A, "lan", MAC_A)
        self.store.binding("10.23.0.2", client, "neighbor")
        self.store.now += 3600
        self.store.binding("10.23.0.2", client, "neighbor")
        self.assertEqual(self.store.resolve("10.23.0.2", 2000), "unattributed")

    def test_new_packet_owner_invalidates_same_poll_stale_lease_confirmation(self):
        self.store.traffic(snapshot(value=100), {})
        self.store.now = 1015
        old = self.store.client(MAC_A, "lan", MAC_A)
        self.store.binding("10.23.0.2", old, "dhcp_lease")
        self.store.traffic(snapshot(mac=MAC_B, value=50), {})
        self.assertEqual(self.store.resolve("10.23.0.2", 1010), "unattributed")

    def test_ethernet_download_length_is_normalized(self):
        row = kernel_samples(snapshot(value=142, meter="lan_down"), "router")[0]
        self.assertEqual(row["bytes"], 128)

    def test_observer_local_bytes_do_not_create_a_lan_client_or_lose_epoch(self):
        data = snapshot()
        data["nftables"].append(
            {
                "counter": {
                    "table": "test",
                    "name": "local_up",
                    "bytes": 33,
                    "packets": 1,
                }
            }
        )
        self.store.traffic(data, {})
        self.assertEqual(self.values()["observer_local"], 33)
        self.assertEqual(
            self.store.db.execute("SELECT count(*) FROM clients").fetchone()[0], 1
        )
        self.store.now = 10000
        self.store.prune()
        self.assertEqual(
            self.store.db.execute(
                "SELECT start FROM counter_epochs WHERE client='observer_local'"
            ).fetchone()[0],
            1000,
        )

    def test_randomized_mac_and_hostname_do_not_merge_identities(self):
        a = self.store.client(MAC_A, "lan", MAC_A, hostname="same-name")
        b = self.store.client(MAC_B, "lan", MAC_B, hostname="same-name")
        self.assertNotEqual(a, b)
        self.assertEqual(mac_address([2, 0, 0, 0, 0, 1]), MAC_A)

    def test_counter_overflow_has_bounded_unattributed_identity(self):
        config = {**CONFIG, "maxClients": 1}
        self.store.config = config
        self.store.traffic(snapshot(value=100), {})
        self.store.traffic(snapshot(mac=MAC_B, value=50), {})
        self.assertEqual(self.values()["unattributed"], 50)
        self.assertEqual(
            self.store.db.execute("SELECT count(*) FROM clients").fetchone()[0], 1
        )

    def test_metadata_change_does_not_recreate_kernel_tables(self):
        config = {
            **CONFIG,
            "lanInterface": "lan0",
            "uplinkInterface": "wan0",
            "tailnetInterface": "tailscale0",
        }
        self.assertEqual(
            rules(config)[1],
            rules({**config, "knownClients": {MAC_A: {"name": "Friendly"}}})[1],
        )

    def test_metadata_cannot_inject_prometheus_labels(self):
        self.store.client(MAC_A, "lan", MAC_A, hostname='name"\\\nmetric{bad="1"}')
        for line in self.store.metrics().splitlines():
            if line.startswith("network_client_info") and MAC_A in line:
                self.assertIn('name="name\\"\\\\metric{bad=\\"1\\"}"', line)

    def test_dns_forward_and_reply_are_not_queries(self):
        self.store.dns_record({"MESSAGE": "forwarded example.test to 127.0.0.1#5353"})
        self.store.dns_record({"MESSAGE": "reply example.test is 203.0.113.1"})
        self.assertEqual(self.values(), {})

    def test_tailnet_reassigned_ip_is_not_given_old_bytes(self):
        data = snapshot()
        data["nftables"][1] = {
            "set": {
                "table": "test",
                "name": "exit_up4",
                "elem": [
                    {
                        "elem": {
                            "val": "100.64.0.2",
                            "counter": {"bytes": 100, "packets": 1},
                        }
                    }
                ],
            }
        }
        a = {"100.64.0.2": {"node": "node-a", "hostname": "client"}}
        self.store.traffic(data, a)
        self.store.now += 15
        data["nftables"][1]["set"]["elem"][0]["elem"]["counter"]["bytes"] = 200
        b = {"100.64.0.2": {"node": "node-b", "hostname": "client"}}
        self.store.traffic(data, b)
        self.assertEqual(self.values(), {"unattributed": 200})


if __name__ == "__main__":
    unittest.main()
