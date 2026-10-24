# Passive network accounting

`mine.network-accounting` writes persistent Prometheus textfiles through the
existing node exporter. It adds no HTTP server. The monitoring-services module
provisions two linked dashboards in the **Network** folder. Real identities,
addresses, and display titles belong to private consumer configuration.

## Observation contract

| Role              | Path label     | Measurement                                                                     |
| ----------------- | -------------- | ------------------------------------------------------------------------------- |
| router            | `direct_wan`   | Accepted LAN/uplink forwarding                                                  |
| gateway           | `lan_vpn`      | Direct-upstream LAN clients routed through the VPN                              |
| gateway           | `tailnet_exit` | Decapsulated tailnet clients routed through the VPN                             |
| gateway, endpoint | `peer_service` | Local input/output over the tailnet interface, excluding forwarded exit traffic |
| router, gateway   | `local_uplink` | Observer-generated/terminated uplink traffic, excluded from forwarded clients   |

Upload is counted at forward priority 50, after filtering and before SNAT. LAN
keys contain the actual source MAC and IP. Accepted uplink-to-LAN packets receive
reserved mark bit `0x10000000`; LAN netdev egress counts their resolved destination
MAC/IP, clears that bit while preserving other marks, and subtracts the 14-byte
Ethernet header per skb. Untagged Ethernet/veth LAN interfaces are supported.
Reserve that mark bit for accounting; it does not select routes or queues.

LAN accounting follows the current IPv4 topology; tailnet exit/service meters
support IPv4 and IPv6. Add IPv6 LAN meters before enabling IPv6 LAN routing.

Counter chains supply no accept/drop forwarding decisions. Dynamic-set exhaustion
falls through to explicit overflow counters without dropping the packet. Router
flow offload is rejected at evaluation; runtime flowtables make accounting invalid
instead of silently missing accelerated traffic. Firewall reloads must replace
their own tables with `flushRuleset = false`, retaining the sampler-owned tables.

Physical ISP usage, VPN transfer counters, and logical bytes are overlapping
layers. A remote exit client's traffic traverses both tailnet transport and VPN
transport. These views must not be summed into purported unique-traffic totals.

## Identity and evidence

LAN series use MAC-scoped IDs; changing IPs and names are separate metadata. Two
MACs reusing an IP cannot inherit each other's old bytes, even between polls.
Private/randomized MACs represent observed identities, not immutable physical
devices. Hostname similarity never merges them.

Tailnet keys use authenticated tunnel addresses before NAT. Attribution to a
control-plane node ID requires the same IP/node relationship at both ends of a
normal interval. New/reassigned addresses, resets, missing peers, and long gaps
produce explicit **unattributed** bytes. Hostnames are never traffic identity.

`knownClients` annotates exact MACs or node IDs with friendly names and notes.
`addressAnnotations` supplies expected static workload names, explicitly marked
`configured_address`; it never changes counter identity. Annotation grants no trust.

Router inventory reads networkd DHCP leases and the neighbor cache passively.
`ExpirationRealtimeUSec` is Unix time; `ExpirationUSec` is monotonic. Lease/cache
presence does not refresh activity. Positive traffic deltas and attributed DNS
queries do. No sleeping-client probes are sent.

DNS query counters and the journal cursor commit together. Historical DNS uses
confirmed IP/identity intervals at the event timestamp, including replay after a
restart. Uncertainty remains unresolved. Domains, URLs, and flows are never
Prometheus labels; DNS domains remain JSON fields in Loki. Structured appearance,
lease-change, binding, conflict, and resumed-activity events support investigation.

## Durability and bounds

- Collection defaults to 15 seconds; services have bounded execution, 256 MiB RAM,
  and limited tasks. Only the fixed-table sampler has `CAP_NET_ADMIN`; the
  unprivileged collector has journal read access and state/textfile write access.
- Kernel sets have 4,096 keys each and expire after 24 hours idle. There are at
  most 1,024 remembered clients; overflow uses an unattributed series.
- A process-free table-owner unit retains rules across individual collection
  restarts and removes its own counter tables when stopped or disabled. Persistent
  SQLite history remains available for re-enabling collection.
- Identity/binding history retains 180 days with a 100,000-interval ceiling;
  exported address relationships are capped at 4,096. Inactive inventory remains
  visible for 90 days. Pruning is hourly.
- SQLite stores cumulative counters, raw baselines, boot/table generations,
  first/activity times, binding intervals, and the journal cursor. LXCs need a
  persistent mount at `/var/lib/network-accounting`.
- Table handles and boot IDs detect replacement even if a new counter exceeds
  its old value. Durable baselines prevent duplicate accounting after restart.
- A normal collector outage preserves MAC-keyed kernel counts; a very long outage
  can outlive idle keys. Power loss/table replacement can lose the final
  unpersisted interval. Reset/gap counts, freshness, component health, validity,
  capacity, and unattributed bytes are exposed.
- Event outbox delivery is at-least-once (`event_id` identifies possible replay).
  Traffic/DNS counter processing is transactionally exactly-once within retained
  state. Restored old database backups can roll counters back and require a new
  coverage epoch.

## Query and dashboard semantics

Rates use `rate` with Grafana's rate interval. Physical interface totals use
reset-aware `increase`. Client range totals subtract durable counters at range
boundaries, grouping away scrape-job changes. An epoch gauge supplies a zero
baseline only for genuinely new counters, including their first burst. Missing
old baselines and negative deltas remain **No data**, not lifetime usage.
Inactive counters remain exported, so month-to-date totals read only boundary
samples rather than scanning a month's raw samples for every client.
Boundary precision is the scrape interval; history begins at deployment.

Use inventory links, then traffic and attributed events/DNS. Raw DHCP/DNS IP
filters are separately labelled evidence, not retrospective joins to today's IP
owner. Same-subnet switched traffic, nearby wireless discovery, uninstrumented
tailnet peers, cached DNS, and encrypted DNS bypassing the router are outside
these observation points. Counts include retransmissions and precede later
qdisc/device drops. skb segmentation/coalescing and framing differences mean
these are operational figures, not an ISP billing meter.

## Verification

From the public flake root:

```fish
python3 -B -m unittest discover -s modules/nixos/network-accounting -p 'test_*.py'
python3 -B -m unittest discover -s modules/nixos/tailscale -p 'test_*.py'
python3 -B modules/nixos/network-accounting/verify_namespace.py --remote MANAGEMENT_HOST
python3 -B modules/nixos/tailscale/verify_egress_namespace.py --remote MANAGEMENT_HOST
./format.fish
```

The isolated namespace test uses existing SSH access, unprivileged user/network
namespaces, veth links, real NAT, and short UDP flows. It checks direction,
normalization, tailnet/LAN separation, filter drops, IP reuse, and router-local
exclusion without changing host networking. Pure tests are also exposed as the
`network-accounting-tests` flake check; building checks is an operator action.

The separate egress test verifies client/gateway guards with IPv4/IPv6, existing
conntrack, early ACCEPT, marked daemon transport, route loss, Docker DNAT and
exact-source backend ingress. These forwarding guards run before accounting's
priority 50 hook; accounting never grants forwarding permission. Real enrollment,
encrypted-path performance and service readiness still require operator rollout.

For guarded exit clients with guest-local Docker bridges, declare
`mine.tailscale.egress.localNetworks`. The egress guard reconciles priority-5100,
protocol-195 rules that consult non-default main routes for those CIDRs before
Tailscale's exit table. This preserves local database connectivity without
allowing an underlay default route. The namespace test covers IPv4/IPv6 bridge
capture, exception idempotency/removal and continued exit routing.
