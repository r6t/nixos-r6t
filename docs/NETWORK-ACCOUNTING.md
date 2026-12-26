# Passive network accounting

`mine.network-accounting` writes Prometheus textfiles through the existing node
exporter; no HTTP server. Monitoring-services provisions the **Network**
dashboards. Identities, addresses, and titles belong to private configuration.

## Observation contract

| Role              | Path label     | Measurement                                           |
| ----------------- | -------------- | ----------------------------------------------------- |
| router            | `direct_wan`   | Accepted LAN/uplink forwarding                        |
| gateway           | `lan_vpn`      | Direct-upstream LAN clients routed through the VPN    |
| gateway           | `tailnet_exit` | Decapsulated tailnet clients routed through the VPN   |
| gateway, endpoint | `peer_service` | Local tailnet-interface I/O, excluding forwarded exit |
| router, gateway   | `local_uplink` | Observer-generated/terminated uplink traffic          |

Upload counts at forward priority 50, after filtering, before SNAT; LAN keys
carry the actual source MAC/IP (untagged Ethernet/veth only). Accepted
uplink-to-LAN packets get reserved mark bit `0x10000000` — accounting-only, it
selects no routes or queues; LAN netdev egress counts the resolved destination
MAC/IP, clears the bit preserving other marks, and subtracts the 14-byte
Ethernet header per skb.

LAN meters are IPv4-only; add IPv6 meters before enabling IPv6 LAN routing
(tailnet exit/service already support it). Counter chains never forward; set
exhaustion falls through to overflow counters without dropping. Router flow
offload is rejected at evaluation: runtime flowtables silently invalidate
accounting. Firewall reloads must keep `flushRuleset = false`, retaining
sampler-owned tables.

## Identity and evidence

- LAN series key on MAC-scoped IDs; IPs/names are metadata. MACs reusing an IP
  never inherit each other's bytes; randomized MACs are observed identities,
  not devices. `knownClients` and `addressAnnotations` annotate; neither
  changes identity nor grants trust.
- Tailnet keys use authenticated pre-NAT tunnel addresses. Node-ID attribution
  needs the same IP/node relationship at both ends of an interval, else bytes
  are explicitly **unattributed**. Hostnames are never traffic identity.
- Router inventory reads networkd DHCP leases and the neighbor cache passively;
  `ExpirationRealtimeUSec` is Unix time, `ExpirationUSec` monotonic. Presence
  never refreshes activity — traffic deltas and attributed DNS queries do.
- DNS counters and the journal cursor commit together; historical DNS resolves
  via confirmed identity intervals at the event timestamp, including replay.
  Domains/URLs/flows are never Prometheus labels; DNS domains stay JSON fields
  in Loki.

## Durability and bounds

- The process-free table-owner unit retains rules across collector restarts,
  removing its tables when stopped/disabled; SQLite history persists for
  re-enablement. LXCs need a persistent `/var/lib/network-accounting` mount.
- Table handles and boot IDs detect replacement even when new counters exceed
  old; durable baselines prevent duplicate accounting after restart. Normal
  outages preserve MAC-keyed kernel counts; very long outages can outlive the
  24 h idle key expiry; power loss can lose the final unpersisted interval.
- Event outbox is at-least-once (`event_id` dedupes replay); traffic/DNS
  processing is exactly-once within retained state. Restoring an old database
  rolls counters back and requires a new coverage epoch.

## Query and dashboard semantics

Rates use `rate` with Grafana's rate interval; physical totals use reset-aware
`increase`. Client range totals subtract durable counters at range boundaries;
precision is the scrape interval. The epoch gauge zero-baselines only genuinely
new counters; missing baselines and negative deltas stay **No data**, never
lifetime usage. Inactive counters stay exported, so month-to-date totals read
only boundary samples.

Raw DHCP/DNS IP filters are separately labelled evidence, not joins to today's
IP owner. Out of scope: same-subnet switched traffic, wireless discovery,
uninstrumented tailnet peers, cached/encrypted DNS bypassing the router.
Counts include retransmissions and precede qdisc/device drops: operational
figures, not an ISP billing meter. Physical ISP usage, VPN transfer counters,
and logical bytes are overlapping layers; never sum them into unique totals.

## Verification

```fish
python3 -B -m unittest discover -s modules/nixos/network-accounting -p 'test_*.py'
python3 -B -m unittest discover -s modules/nixos/tailscale -p 'test_*.py'
python3 -B modules/nixos/network-accounting/verify_namespace.py --remote MANAGEMENT_HOST
python3 -B modules/nixos/tailscale/verify_egress_namespace.py --remote MANAGEMENT_HOST
./format.fish
```

All run from the public flake root. Namespace tests exercise real NAT flows in
unprivileged namespaces without touching host networking; pure tests also run
as the `network-accounting-tests` flake check. Egress guards run before
accounting's priority-50 hook; accounting never grants forwarding.
