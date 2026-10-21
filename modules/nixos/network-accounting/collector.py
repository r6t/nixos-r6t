"""Persistent, bounded passive client accounting; Prometheus and journal output."""

# Observation handlers keep each SQL transaction and its evidence together.
# pylint: disable=too-many-locals,too-many-branches,too-many-statements
# pylint: disable=too-many-arguments,too-many-positional-arguments

import argparse
import hashlib
import ipaddress
import json
import os
import re
import sqlite3
import subprocess
import time
from pathlib import Path


def clean(value, limit=128):
    """Bound untrusted DHCP and peer metadata, preserving readable Unicode."""
    return "".join(char for char in str(value) if char.isprintable())[:limit]


def mac_address(value):
    """networkd uses octet arrays; iproute2 uses colon-separated strings."""
    if isinstance(value, list) and len(value) == 6:
        value = ":".join(f"{int(octet):02x}" for octet in value)
    value = str(value).lower()
    if not re.fullmatch(r"(?:[0-9a-f]{2}:){5}[0-9a-f]{2}", value):
        raise ValueError("Invalid Ethernet address")
    if int(value[:2], 16) & 1 or value == "00:00:00:00:00:00":
        raise ValueError("Not a unicast client address")
    return value


def address(value):
    """Parse networkd's octet representation without interpreting it as an int."""
    if isinstance(value, list):
        value = ".".join(str(octet) for octet in value)
    return str(ipaddress.ip_address(value))


def leases(document, now):
    """ExpirationUSec is monotonic; only ExpirationRealtimeUSec is Unix time."""
    result = []
    server = document.get("DHCPServer")
    if not isinstance(server, dict) or "Leases" not in server:
        raise ValueError("networkd DHCPServer.Leases missing")
    for lease in server["Leases"]:
        try:
            mac = mac_address(lease["HardwareAddress"])
            ip = address(lease.get("AddressString", lease.get("Address")))
            expiration = float(lease["ExpirationRealtimeUSec"]) / 1_000_000
            hostname = re.sub(
                r"\\([0-9]{3})",
                lambda match: chr(int(match[1], 10)),
                lease.get("Hostname", ""),
            )
            result.append(
                {
                    "mac": mac,
                    "ip": ip,
                    "hostname": clean(hostname, 64),
                    "expires": expiration,
                    "lease_state": "leased" if expiration > now else "expired",
                }
            )
        except (KeyError, ValueError, TypeError):
            continue
    return result


def peers(document):
    """Use control-plane node IDs, never a mutable hostname as traffic identity."""
    if document.get("BackendState") != "Running":
        raise ValueError("Tailscale backend not Running")
    result = {}
    for peer in (document.get("Peer") or {}).values():
        if not peer.get("ID"):
            continue
        for ip in peer.get("TailscaleIPs", []):
            result[address(ip)] = {
                "node": clean(peer["ID"]),
                "hostname": clean(peer.get("DNSName", "").rstrip("."), 128),
                "online": bool(peer.get("Online")),
            }
    return result


def kernel_samples(snapshot, role):
    """Read nft JSON including concatenations and per-element counter state."""
    generations = {}
    output = []
    for row in snapshot["nftables"]:
        if "table" in row:
            table = row["table"]
            generations[table["name"]] = (
                f"{snapshot['boot_id']}:{table['handle']}:{table.get('comment', '')}"
            )
    for row in snapshot["nftables"]:
        item = row.get("set", row.get("counter"))
        if not item:
            continue
        name = item["name"]
        overflow = name.startswith("overflow_")
        meter = name.removeprefix("overflow_")
        local = meter.startswith("local_")
        if local:
            path = "local_uplink"
            direction = "up" if meter == "local_up" else "down"
        elif meter.startswith("lan_"):
            path = "direct_wan" if role == "router" else "lan_vpn"
            direction = "up" if meter == "lan_up" else "down"
        elif meter.startswith("exit_"):
            path = "tailnet_exit"
            direction = "up" if "_up" in meter else "down"
        elif meter.startswith("peer_"):
            path = "peer_service"
            direction = "up" if "_up" in meter else "down"
        else:
            continue
        elements = (
            [{"elem": {"val": "overflow", "counter": item}}]
            if overflow or local
            else item.get("elem", [])
        )
        for element in elements:
            entry = element.get("elem", element)
            key = entry.get("val")
            counter = entry.get("counter")
            # nft has emitted both a counter object and a singleton expr array.
            if counter is None:
                counter = next(
                    (
                        expr["counter"]
                        for expr in entry.get("expr", [])
                        if "counter" in expr
                    ),
                    None,
                )
            if key is None or counter is None:
                raise ValueError("Unsupported nft counter element representation")
            mac = None
            ip = ""
            if not overflow and not local:
                if meter.startswith("lan_"):
                    mac, ip = key["concat"]
                    mac, ip = mac_address(mac), address(ip)
                else:
                    ip = address(key)
            packets, raw_bytes = int(counter["packets"]), int(counter["bytes"])
            # The netdev egress hook sees a plain Ethernet header; the forward
            # hook sees an IP skb. VLAN interfaces are intentionally unsupported.
            count = raw_bytes - 14 * packets if meter == "lan_down" else raw_bytes
            if count < 0:
                raise ValueError("Impossible Ethernet accounting length")
            output.append(
                {
                    "key": json.dumps([name, key], sort_keys=True),
                    "generation": generations[item["table"]],
                    "path": path,
                    "direction": direction,
                    "mac": mac,
                    "ip": ip,
                    "overflow": overflow,
                    "local": local,
                    "bytes": count,
                    "packets": packets,
                }
            )
    return output


def command_json(command):
    """Read local APIs with bounded execution and no shell."""
    result = subprocess.run(
        command, capture_output=True, text=True, check=False, timeout=10
    )
    # tailscale status returns 1 with useful JSON when stopped.
    if result.returncode not in (0, 1) or not result.stdout.strip().startswith(
        ("{", "[")
    ):
        raise RuntimeError(f"Local observation failed: {command[0]}")
    return json.loads(result.stdout)


class Store:
    """A single transaction commits counters, journal cursor, and an event outbox."""

    def __init__(self, path, config, now):
        self.config = config
        self.now = now
        self.db = sqlite3.connect(path)
        self.db.row_factory = sqlite3.Row
        self.db.executescript("""
          PRAGMA journal_mode=WAL;
          CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS clients (
            id TEXT PRIMARY KEY, identity TEXT, kind TEXT, mac TEXT DEFAULT '',
            ip TEXT DEFAULT '', name TEXT DEFAULT '', hostname TEXT DEFAULT '',
            source TEXT DEFAULT '', known INTEGER DEFAULT 0, notes TEXT DEFAULT '',
            first REAL, observed REAL, activity REAL DEFAULT 0, wan REAL DEFAULT 0,
            dns REAL DEFAULT 0, lease_state TEXT DEFAULT 'absent', expires REAL DEFAULT 0,
            neighbor TEXT DEFAULT 'absent', private_mac INTEGER DEFAULT 0);
          CREATE TABLE IF NOT EXISTS counters (
            client TEXT, path TEXT, direction TEXT, value INTEGER NOT NULL,
            PRIMARY KEY(client,path,direction));
          CREATE TABLE IF NOT EXISTS baselines (
            key TEXT PRIMARY KEY, generation TEXT, bytes INTEGER, packets INTEGER);
          CREATE TABLE IF NOT EXISTS counter_epochs (
            client TEXT, path TEXT, direction TEXT, start REAL,
            PRIMARY KEY(client,path,direction));
          CREATE TABLE IF NOT EXISTS bindings (
            ip TEXT, client TEXT, start REAL, confirmed REAL, source TEXT);
          CREATE INDEX IF NOT EXISTS binding_time ON bindings(ip,start,confirmed);
          CREATE INDEX IF NOT EXISTS binding_retention ON bindings(confirmed);
          CREATE TABLE IF NOT EXISTS outbox (
            id INTEGER PRIMARY KEY AUTOINCREMENT, payload TEXT);
        """)
        if not self.get("started"):
            self.put("started", now)
        self.health = {}

    def get(self, key, default=""):
        """Read durable scalar state."""
        row = self.db.execute("SELECT value FROM meta WHERE key=?", (key,)).fetchone()
        return row[0] if row else default

    def put(self, key, value):
        """Store scalar state in the active transaction."""
        self.db.execute("INSERT OR REPLACE INTO meta VALUES (?,?)", (key, str(value)))

    def event(self, event, **fields):
        """Keep identities/domains in JSON fields, not indexed Loki labels."""
        payload = {"event": event, "timestamp": self.now, **fields}
        self.db.execute(
            "INSERT INTO outbox(payload) VALUES (?)",
            (json.dumps(payload, ensure_ascii=False),),
        )

    def client(self, identity, kind, mac="", ip="", hostname="", source=""):
        """Keep a MAC or node ID independent of changing display metadata."""
        client_id = f"{kind}:" + hashlib.sha256(identity.encode()).hexdigest()[:20]
        existing = self.db.execute(
            "SELECT * FROM clients WHERE id=?", (client_id,)
        ).fetchone()
        if existing is None:
            if (
                self.db.execute("SELECT count(*) FROM clients").fetchone()[0]
                >= self.config["maxClients"]
            ):
                return "unattributed"
            self.db.execute(
                "INSERT INTO clients(id,identity,kind,mac,ip,first,observed,private_mac) "
                "VALUES (?,?,?,?,?,?,?,?)",
                (
                    client_id,
                    identity,
                    kind,
                    mac,
                    ip,
                    self.now,
                    self.now,
                    int(bool(mac) and bool(int(mac[:2], 16) & 2)),
                ),
            )
            self.event(
                "client_appeared",
                client_id=client_id,
                ip=ip,
                mac=mac,
                evidence=source,
                identity=identity,
                identity_kind=kind,
            )
        annotation = self.config.get("knownClients", {}).get(identity, {})
        if existing is not None:
            hostname = hostname or existing["hostname"]
            ip = ip or existing["ip"]
        expected = self.config.get("addressAnnotations", {}).get(ip, "")
        name = clean(annotation.get("name") or hostname or expected or identity)
        evidence = (
            "manual_mac"
            if annotation and mac
            else "manual_node" if annotation else source
        )
        if not annotation and expected and not hostname:
            evidence = "configured_address"
        self.db.execute(
            "UPDATE clients SET name=?,known=?,notes=?,source=?,observed=?,"
            "ip=CASE WHEN ?='' THEN ip ELSE ? END, "
            "hostname=CASE WHEN ?='' THEN hostname ELSE ? END WHERE id=?",
            (
                name,
                int(bool(annotation)),
                clean(annotation.get("notes", ""), 256),
                evidence,
                self.now,
                ip,
                ip,
                hostname,
                hostname,
                client_id,
            ),
        )
        return client_id

    def binding(self, ip, client_id, source):
        """Confirm consecutive observations only; leave uncertainty windows open."""
        if client_id == "unattributed":
            return
        previous = self.db.execute(
            "SELECT rowid,* FROM bindings WHERE ip=? ORDER BY start DESC LIMIT 1", (ip,)
        ).fetchone()
        if (
            previous
            and previous["client"] == client_id
            and self.now - previous["confirmed"] <= 2 * self.config["interval"]
        ):
            self.db.execute(
                "UPDATE bindings SET confirmed=?,source=? WHERE rowid=?",
                (self.now, source, previous["rowid"]),
            )
        else:
            # Another observation in this same collection may have refreshed an
            # old lease/cache owner. Conflicting packet evidence invalidates the
            # whole intervening window, not just the instant of this poll.
            cutoff = float(self.get("sample_time", self.now))
            self.db.execute(
                "UPDATE bindings SET confirmed=min(confirmed,?) "
                "WHERE ip=? AND client!=? AND confirmed>?",
                (cutoff, ip, client_id, cutoff),
            )
            self.db.execute(
                "INSERT INTO bindings VALUES (?,?,?,?,?)",
                (ip, client_id, self.now, self.now, source),
            )
            self.event("binding_observed", client_id=client_id, ip=ip, evidence=source)

    def resolve(self, ip, timestamp):
        """Resolve historical DNS using event time, never the current IP owner."""
        matches = self.db.execute(
            "SELECT DISTINCT client FROM bindings WHERE ip=? AND start<=? AND confirmed>=?",
            (ip, timestamp, timestamp),
        ).fetchall()
        return matches[0][0] if len(matches) == 1 else "unattributed"

    def inventory(self, lease_rows, neighbors):
        """Lease/cache observations explicitly do not refresh activity time."""
        previous = {
            row["id"]: (row["lease_state"], row["expires"])
            for row in self.db.execute("SELECT id,lease_state,expires FROM clients")
        }
        self.db.execute(
            "UPDATE clients SET lease_state='absent',expires=0,neighbor='absent'"
        )
        proofs = {}
        for lease in lease_rows:
            client_id = self.client(
                lease["mac"],
                "lan",
                lease["mac"],
                lease["ip"],
                lease["hostname"],
                "dhcp_lease",
            )
            self.db.execute(
                "UPDATE clients SET lease_state=?,expires=? WHERE id=?",
                (lease["lease_state"], lease["expires"], client_id),
            )
            if previous.get(client_id) != (lease["lease_state"], lease["expires"]):
                self.event(
                    "lease_changed",
                    client_id=client_id,
                    ip=lease["ip"],
                    mac=lease["mac"],
                    hostname=lease["hostname"],
                    lease_state=lease["lease_state"],
                    expires=lease["expires"],
                    evidence="networkd_lease",
                )
            if lease["lease_state"] == "leased":
                proofs.setdefault(lease["ip"], set()).add(client_id)
        for neighbor in neighbors:
            try:
                mac, ip = mac_address(neighbor["lladdr"]), address(neighbor["dst"])
                if ipaddress.ip_address(ip) not in ipaddress.ip_network(
                    self.config["lanCidr"]
                ):
                    continue
            except (KeyError, ValueError):
                continue
            client_id = self.client(mac, "lan", mac, ip, source="neighbor_cache")
            state = ",".join(neighbor.get("state", []))
            self.db.execute(
                "UPDATE clients SET neighbor=? WHERE id=?",
                (clean(state, 32), client_id),
            )
            if state not in ("FAILED", "INCOMPLETE"):
                proofs.setdefault(ip, set()).add(client_id)
        for ip, identities in proofs.items():
            if len(identities) == 1:
                self.binding(ip, next(iter(identities)), "dhcp_or_neighbor")
            else:
                self.event("identity_conflict", ip=ip, client_ids=sorted(identities))

    def add_counter(self, client_id, path, direction, value):
        """Accumulate deltas durably, including clients that disappear."""
        self.db.execute(
            "INSERT INTO counters VALUES (?,?,?,?) ON CONFLICT(client,path,direction) "
            "DO UPDATE SET value=value+excluded.value",
            (client_id, path, direction, value),
        )
        self.db.execute(
            "INSERT OR IGNORE INTO counter_epochs VALUES (?,?,?,?)",
            (client_id, path, direction, self.now),
        )

    def traffic(self, snapshot, peer_map):
        """Each packet's LAN MAC survives polling gaps and IP reassignment."""
        samples = kernel_samples(snapshot, self.config["role"])
        previous_sample = float(self.get("sample_time", 0))
        if previous_sample and self.now - previous_sample > 2 * self.config["interval"]:
            self.event("collection_gap", since=previous_sample)
            self.put("gaps", int(self.get("gaps", 0)) + 1)
        old_peers = json.loads(self.get("peer_map", "{}"))
        seen = set()
        traffic_bindings = {}
        for sample in samples:
            key = sample["key"]
            seen.add(key)
            old = self.db.execute(
                "SELECT * FROM baselines WHERE key=?", (key,)
            ).fetchone()
            reset = old is not None and (
                old["generation"] != sample["generation"]
                or old["bytes"] > sample["bytes"]
            )
            delta = (
                sample["bytes"] - old["bytes"]
                if old is not None and not reset
                else sample["bytes"]
            )
            if reset:
                self.put("resets", int(self.get("resets", 0)) + 1)
            self.db.execute(
                "INSERT OR REPLACE INTO baselines VALUES (?,?,?,?)",
                (key, sample["generation"], sample["bytes"], sample["packets"]),
            )
            client_id = "unattributed"
            if sample["local"]:
                self.add_counter(
                    "observer_local", sample["path"], sample["direction"], max(delta, 0)
                )
                continue
            if sample["mac"]:
                if not delta:
                    continue
                client_id = self.client(
                    sample["mac"],
                    "lan",
                    sample["mac"],
                    sample["ip"],
                    source="packet_mac",
                )
                if sample["direction"] == "up":
                    traffic_bindings.setdefault(sample["ip"], set()).add(client_id)
            elif not sample["overflow"]:
                peer = peer_map.get(sample["ip"])
                # A new/reassigned IP or an unobserved interval is not evidence
                # for attributing previously accumulated bytes to today's node.
                if (
                    peer
                    and old_peers.get(sample["ip"], {}).get("node") == peer["node"]
                    and previous_sample
                    and self.now - previous_sample <= 2 * self.config["interval"]
                    and not reset
                ):
                    client_id = self.client(
                        peer["node"],
                        "tailnet",
                        ip=sample["ip"],
                        hostname=peer["hostname"],
                        source="tailscale_node",
                    )
            self.add_counter(
                client_id, sample["path"], sample["direction"], max(delta, 0)
            )
            if delta and client_id != "unattributed":
                row = self.db.execute(
                    "SELECT activity FROM clients WHERE id=?", (client_id,)
                ).fetchone()
                if self.now - row[0] > 300:
                    self.event(
                        "activity_resumed",
                        client_id=client_id,
                        ip=sample["ip"],
                        path=sample["path"],
                        evidence="traffic_counter",
                    )
                self.db.execute(
                    "UPDATE clients SET activity=?,"
                    "wan=CASE WHEN ?='peer_service' THEN wan ELSE ? END WHERE id=?",
                    (self.now, sample["path"], self.now, client_id),
                )
        for row in self.db.execute("SELECT key FROM baselines").fetchall():
            if row[0] not in seen:
                self.db.execute("DELETE FROM baselines WHERE key=?", (row[0],))
        for ip, identities in traffic_bindings.items():
            if len(identities) == 1:
                self.binding(ip, next(iter(identities)), "packet_mac")
            else:
                self.event("identity_conflict", ip=ip, client_ids=sorted(identities))
        self.put("peer_map", json.dumps(peer_map))
        self.put("sample_time", snapshot.get("timestamp", self.now))
        self.put("wireguard", json.dumps(snapshot.get("wireguard", [])))
        self.put(
            "key_counts",
            json.dumps(
                {
                    row["set"]["name"]: len(row["set"].get("elem", []))
                    for row in snapshot["nftables"]
                    if "set" in row
                }
            ),
        )

    def dns_record(self, record):
        """Only dnsmasq query lines are queries; replies/forwards are not counted."""
        match = re.match(
            r"^query\[([^\]]+)\] (\S+) from ([0-9a-fA-F:.]+)(?:$|\s)",
            record.get("MESSAGE", ""),
        )
        if not match:
            return
        ip = address(match[3])
        if ipaddress.ip_address(ip) not in ipaddress.ip_network(self.config["lanCidr"]):
            return
        timestamp = int(record["__REALTIME_TIMESTAMP"]) / 1_000_000
        client_id = self.resolve(ip, timestamp)
        self.add_counter(client_id, "dns", "queries", 1)
        self.db.execute(
            "UPDATE clients SET dns=max(dns,?),activity=max(activity,?) WHERE id=?",
            (timestamp, timestamp, client_id),
        )
        self.event(
            "dns_query",
            timestamp=timestamp,
            client_id=client_id,
            ip=ip,
            query_type=clean(match[1], 16),
            domain=clean(match[2], 253),
            evidence=(
                "event_time_binding" if client_id != "unattributed" else "unresolved"
            ),
            binding_sources=[
                row[0]
                for row in self.db.execute(
                    "SELECT DISTINCT source FROM bindings WHERE ip=? AND client=? "
                    "AND start<=? AND confirmed>=?",
                    (ip, client_id, timestamp, timestamp),
                )
            ],
        )

    def component(self, name, success):
        """Persist last success independently for partial collection failures."""
        self.health[name] = int(success)
        if success:
            self.put(f"success_{name}", self.now)

    def prune(self):
        """Bound identity history and retain inactive counter series for queries."""
        if self.now - float(self.get("last_prune", 0)) < 3600:
            return
        cutoff = self.now - self.config["historyDays"] * 86400
        self.db.execute("DELETE FROM bindings WHERE confirmed<?", (cutoff,))
        self.db.execute(
            "DELETE FROM counters WHERE client IN "
            "(SELECT id FROM clients WHERE observed<? AND known=0)",
            (cutoff,),
        )
        self.db.execute("DELETE FROM clients WHERE observed<? AND known=0", (cutoff,))
        self.db.execute(
            "DELETE FROM counter_epochs WHERE client NOT IN ('unattributed','observer_local') "
            "AND client NOT IN (SELECT id FROM clients)"
        )
        self.db.execute(
            "DELETE FROM bindings WHERE rowid IN "
            "(SELECT rowid FROM bindings ORDER BY confirmed DESC LIMIT -1 OFFSET 100000)"
        )
        self.put("last_prune", self.now)

    def metrics(self):
        """Export stable counters separately from bounded, changing metadata."""
        lines = []
        types = set()

        def metric(name, value, labels=None, kind="gauge"):
            if name not in types:
                lines.append(f"# TYPE {name} {kind}")
                types.add(name)
            encoded = ""
            if labels:
                encoded = (
                    "{"
                    + ",".join(
                        f"{key}={json.dumps(str(val), ensure_ascii=False)}"
                        for key, val in labels.items()
                    )
                    + "}"
                )
            lines.append(f"{name}{encoded} {value}")

        metric("network_accounting_started_timestamp_seconds", self.get("started"))
        metric(
            "network_accounting_sample_timestamp_seconds", self.get("sample_time", 0)
        )
        metric("network_accounting_gaps_total", self.get("gaps", 0), kind="counter")
        metric("network_accounting_resets_total", self.get("resets", 0), kind="counter")
        metric("network_accounting_valid", self.get("valid", 0))
        metric("network_accounting_clients_limit", self.config["maxClients"])
        metric("network_accounting_keys_limit", self.config["maxKeys"])
        for meter, count in json.loads(self.get("key_counts", "{}")).items():
            metric("network_accounting_keys", count, {"set": meter})
        metric(
            "network_client_info",
            1,
            {
                "client_id": "unattributed",
                "name": "Unattributed (no identity proof)",
                "known": 0,
                "kind": "unattributed",
            },
        )
        for component, success in self.health.items():
            metric(
                "network_accounting_collection_success",
                success,
                {"collector": component},
            )
            metric(
                "network_accounting_last_success_timestamp_seconds",
                self.get(f"success_{component}", 0),
                {"collector": component},
            )
        for row in self.db.execute(
            "SELECT * FROM clients WHERE observed>=? OR known=1",
            (self.now - self.config["exportDays"] * 86400,),
        ):
            labels = {"client_id": row["id"]}
            metric(
                "network_client_info",
                1,
                {
                    **labels,
                    "name": row["name"],
                    "hostname": row["hostname"],
                    "mac": row["mac"],
                    "identity": row["identity"],
                    "ip": row["ip"],
                    "kind": row["kind"],
                    "known": row["known"],
                    "source": row["source"],
                    "notes": row["notes"],
                    "private_mac": row["private_mac"],
                    "annotation_kind": clean(
                        self.config.get("knownClients", {})
                        .get(row["identity"], {})
                        .get("kind", ""),
                        64,
                    ),
                    "lease_state": row["lease_state"],
                    "neighbor_state": row["neighbor"],
                },
            )
            for field in ("first", "observed", "activity", "wan", "dns", "expires"):
                metric(f"network_client_{field}_timestamp_seconds", row[field], labels)
        for row in self.db.execute("SELECT * FROM counters"):
            metric(
                (
                    "network_client_dns_queries_total"
                    if row["path"] == "dns"
                    else "network_client_bytes_total"
                ),
                row["value"],
                {
                    "client_id": row["client"],
                    **(
                        {}
                        if row["path"] == "dns"
                        else {"path": row["path"], "direction": row["direction"]}
                    ),
                },
                "counter",
            )
        for row in self.db.execute("SELECT * FROM counter_epochs"):
            metric(
                "network_client_counter_started_timestamp_seconds",
                row["start"],
                {
                    "client_id": row["client"],
                    "path": row["path"],
                    "direction": row["direction"],
                },
            )
        for row in self.db.execute(
            "SELECT ip,client,max(confirmed) AS seen FROM bindings "
            "GROUP BY ip,client ORDER BY seen DESC LIMIT ?",
            (self.config["maxKeys"],),
        ):
            metric(
                "network_client_address_last_observed_timestamp_seconds",
                row["seen"],
                {"client_id": row["client"], "ip": row["ip"]},
            )
        for key, value in json.loads(self.get("qdisc", "{}")).items():
            device, tin, field = key.split("|")
            metric(
                f"network_cake_{field}",
                value,
                {"device": device, "tin": tin},
                "counter" if field.endswith("_total") else "gauge",
            )
        for peer in json.loads(self.get("wireguard", "[]")):
            for field in ("received", "sent"):
                metric(
                    f"network_wireguard_{field}_bytes_total",
                    peer[field],
                    {"peer": peer["peer"]},
                    "counter",
                )
            metric(
                "network_wireguard_latest_handshake_timestamp_seconds",
                peer["handshake"],
                {"peer": peer["peer"]},
            )
        lines.extend(json.loads(self.get("tailnet_metrics", "[]")))
        return "\n".join(lines) + "\n"


def collect_journal(store):
    """Stream a bounded batch; commit its cursor with query counter increments."""
    cursor = store.get("journal_cursor")
    command = [
        "journalctl",
        "-u",
        "dnsmasq.service",
        "-o",
        "json",
        "--no-pager",
        "--no-tail",
        "--output-fields=__CURSOR,__REALTIME_TIMESTAMP,MESSAGE",
    ]
    command += (
        [f"--after-cursor={cursor}"]
        if cursor
        else [f"--since=@{store.get('journal_since', store.get('started'))}"]
    )
    with subprocess.Popen(
        command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True
    ) as process:
        for index, line in enumerate(process.stdout):
            if index >= 10000:
                process.terminate()
                process.wait(timeout=5)
                return
            record = json.loads(line)
            store.dns_record(record)
            if "__CURSOR" in record:
                store.put("journal_cursor", record["__CURSOR"])
        process.wait(timeout=5)
        if process.returncode:
            store.put("journal_cursor", "")
            store.put("journal_since", store.now)
            store.event("journal_gap", evidence="cursor_unavailable")
            raise RuntimeError("Journal cursor unavailable; a gap was recorded")


def collect_cake(store):
    """Export only CAKE root/tin statistics; no per-flow labels."""
    values = {}
    fields = {
        "backlog_bytes": "backlog_bytes",
        "avg_delay_us": "delay_seconds",
        "peak_delay_us": "peak_delay_seconds",
        "drops": "drops_total",
        "ecn_mark": "ecn_marks_total",
        "ack_drops": "ack_drops_total",
    }
    for qdisc in command_json(["tc", "-j", "-s", "qdisc", "show"]):
        if qdisc.get("kind") != "cake":
            continue
        for index, tin in enumerate(qdisc.get("tins", [])):
            for source, target in fields.items():
                if source in tin:
                    values[f"{qdisc['dev']}|{index}|{target}"] = tin[source] / (
                        1_000_000 if source.endswith("_us") else 1
                    )
    store.put("qdisc", json.dumps(values))


def collect(config, state, output):
    """Allow partial failure while maintaining last-good data and freshness."""
    now = time.time()
    store = Store(state / "clients.sqlite", config, now)
    peer_map = {}
    if config["role"] != "router":
        try:
            peer_map = peers(command_json(["tailscale", "status", "--json"]))
            for ip, peer in peer_map.items():
                peer_id = store.client(
                    peer["node"],
                    "tailnet",
                    ip=ip,
                    hostname=peer["hostname"],
                    source="tailscale_node",
                )
                store.binding(ip, peer_id, "tailscale_node")
            store.component("tailnet", True)
            native = subprocess.run(
                ["tailscale", "metrics", "print"],
                capture_output=True,
                text=True,
                check=True,
                timeout=5,
            ).stdout
            allowed = (
                r"^tailscaled_(?:inbound|outbound|health_messages|home_derp_region_id)"
                r"[a-z_]*(?:\{| )"
            )
            store.put(
                "tailnet_metrics",
                json.dumps(
                    [line for line in native.splitlines() if re.match(allowed, line)]
                ),
            )
        except (ValueError, RuntimeError, subprocess.SubprocessError):
            store.component("tailnet", False)
    if config["role"] in ("router", "gateway"):
        try:
            neighbors = command_json(
                ["ip", "-j", "neigh", "show", "dev", config["lanInterface"]]
            )
            lease_rows = []
            if config["role"] == "router":
                lease_rows = leases(
                    command_json(
                        ["networkctl", "--json=short", "status", config["lanInterface"]]
                    ),
                    now,
                )
            store.inventory(lease_rows, neighbors)
            store.component("inventory", True)
        except (ValueError, RuntimeError, subprocess.SubprocessError):
            store.component("inventory", False)
    try:
        snapshot = json.loads(
            Path("/run/network-accounting/snapshot.json").read_text(encoding="utf-8")
        )
        if (
            now - snapshot["timestamp"] > 2 * config["interval"]
            or snapshot["flow_offload"]
        ):
            raise ValueError("Stale snapshot or flow offload enabled")
        store.traffic(snapshot, peer_map)
        if config["role"] == "gateway":
            store.component("wireguard", snapshot.get("wireguard_ok", False))
        store.put("valid", 1)
        store.component("accounting", True)
    except (OSError, ValueError, KeyError):
        store.put("valid", 0)
        store.component("accounting", False)
    if config["collectDns"]:
        try:
            collect_journal(store)
            store.component("dns", True)
        except (ValueError, RuntimeError, subprocess.SubprocessError):
            store.component("dns", False)
    if config["role"] == "router":
        try:
            collect_cake(store)
            store.component("cake", True)
        except (ValueError, RuntimeError, subprocess.SubprocessError):
            store.component("cake", False)
    store.prune()
    store.db.commit()
    temporary = output.with_suffix(".tmp")
    temporary.write_text(store.metrics(), encoding="utf-8")
    os.replace(temporary, output)
    # At-least-once event delivery; counters/cursors are exactly-once in SQLite.
    for row in store.db.execute(
        "SELECT * FROM outbox ORDER BY id LIMIT 10000"
    ).fetchall():
        payload = json.loads(row["payload"])
        print(
            json.dumps({"event_id": row["id"], **payload}, ensure_ascii=False),
            flush=True,
        )
        store.db.execute("DELETE FROM outbox WHERE id=?", (row["id"],))
    store.db.commit()
    store.db.close()


def main():
    """Collect one sample, allowing systemd to bound duration and memory."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", required=True)
    parser.add_argument("--state", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    collect(
        json.loads(Path(args.config).read_text(encoding="utf-8")),
        args.state,
        args.output,
    )


if __name__ == "__main__":
    main()
