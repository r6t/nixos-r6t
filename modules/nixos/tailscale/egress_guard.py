"""Persistent nftables guards outside Tailscale's early ACCEPT chains."""

import argparse
import ipaddress
import json
import re
import subprocess
from pathlib import Path


def interface_name(value):
    """Configuration is immutable, but never interpolate arbitrary nft syntax."""
    if not re.fullmatch(r"[a-zA-Z0-9_.-]{1,15}", value):
        raise ValueError("Invalid interface")
    return value


def host_routes(servers):
    """Normalize tunnel-only DNS servers into host routes keyed by family."""
    routes = {4: set(), 6: set()}
    for server in servers:
        address = ipaddress.ip_address(server)
        prefix = 32 if address.version == 4 else 128
        routes[address.version].add(f"{address}/{prefix}")
    return routes


def local_routes(
    networks, dns_servers=(), ip_command="ip", run_command=None
):  # pylint: disable=too-many-locals
    """Keep guest-local bridges and tunnel-only DNS servers in the main table.

    These narrowly scoped rules precede Tailscale's table 52 lookup, suppress
    main-table defaults, and leave the persistent underlay drop rules intact.
    Only rules at our reserved priority AND protocol are reconciled. DNS
    servers get host routes so Tailscale's CGNAT range can never capture them.
    """
    desired = {4: set(), 6: set()}
    for value in networks:
        network = ipaddress.ip_network(value, strict=True)
        if network.prefixlen == 0:
            raise ValueError("A local-network exception cannot be a default route")
        desired[network.version].add(str(network))
    for family, routes in host_routes(dns_servers).items():
        desired[family].update(routes)
    runner = run_command or subprocess.run
    added = removed = 0
    for family in (4, 6):
        base = [ip_command, f"-{family}"]
        result = runner(
            [*base, "-j", "rule", "show"],
            capture_output=True,
            text=True,
            check=True,
            timeout=10,
        )
        owned = []
        for rule in json.loads(result.stdout):
            if rule.get("priority") != 5100 or str(rule.get("protocol")) != "195":
                continue
            if (
                str(rule.get("table")) not in ("main", "254")
                or rule.get("suppress_prefixlen") != 0
            ):
                raise RuntimeError(
                    "Reserved local-route rule has unexpected routing policy"
                )
            address = rule.get("dst", "all")
            if address == "all":
                address = "0.0.0.0/0" if family == 4 else "::/0"
            elif "/" not in address:
                address += f"/{rule.get('dstlen', 32 if family == 4 else 128)}"
            owned.append(str(ipaddress.ip_network(address, strict=False)))
        for network in sorted(desired[family] - set(owned)):
            runner(
                [
                    *base,
                    "rule",
                    "add",
                    "priority",
                    "5100",
                    "protocol",
                    "195",
                    "to",
                    network,
                    "lookup",
                    "main",
                    "suppress_prefixlength",
                    "0",
                ],
                capture_output=True,
                text=True,
                check=True,
                timeout=10,
            )
            added += 1
        for network in owned:
            if network in desired[family]:
                continue
            runner(
                [
                    *base,
                    "rule",
                    "del",
                    "priority",
                    "5100",
                    "protocol",
                    "195",
                    "to",
                    network,
                    "lookup",
                    "main",
                    "suppress_prefixlength",
                    "0",
                ],
                capture_output=True,
                text=True,
                check=True,
                timeout=10,
            )
            removed += 1
    return {
        "local_networks": sorted(desired[4] | desired[6]),
        "added": added,
        "removed": removed,
    }


def guard_rules(config):  # pylint: disable=too-many-locals
    """Forward guards run after iptables but before accounting priority 50."""
    mode = config["mode"]
    if mode not in ("client", "gateway"):
        raise ValueError("Unknown guard role")
    underlay = interface_name(config["underlayInterface"])
    tail = interface_name(config.get("tailnetInterface", "tailscale0"))
    name = "tailnet_workload_guard" if mode == "client" else "vpn_exit_guard"
    body = [
        f"counter {counter} {{ }}"
        for counter in (
            "underlay_dropped",
            "forward_dropped",
            "backend_dropped",
            "transport_allowed",
        )
    ]
    if mode == "client":
        forward = f'oifname "{underlay}" counter name forward_dropped drop'
        policy = "accept"
    else:
        wireguard = interface_name(config["wireguardInterface"])
        lan = str(ipaddress.IPv4Network(config["lanCidr"], strict=False))
        forward = f"""
  iifname "{tail}" oifname "{wireguard}" accept
  iifname "{underlay}" ip saddr {lan} oifname "{wireguard}" accept
  iifname "{wireguard}" oifname {{ "{tail}", "{underlay}" }} ct state established,related accept
 counter name forward_dropped
"""
        policy = "drop"
    body.append(f"""chain forward_guard {{
 type filter hook forward priority 10; policy {policy};
 {forward}
}}
""")
    extra = ""
    if mode == "gateway":
        mark = int(config.get("wireguardMark", 51820))
        if not 1 <= mark <= 0xFFFFFFFF:
            raise ValueError("Invalid WireGuard transport mark")
        extra = f"""
 oifname "{underlay}" meta l4proto udp meta mark {mark} counter name transport_allowed return
 oifname "{underlay}" ip daddr {lan} ct state established,related return
"""
    # The bypass mark is applied by tailscaled to its own transport sockets.
    # Client FORWARD rejects all underlay forwarding even with a forged mark.
    neighbors = "{ nd-neighbor-solicit, nd-neighbor-advert }"
    body.append(f"""chain postrouting_guard {{
 type filter hook postrouting priority 200; policy accept;
 oifname "{underlay}" meta mark & 0xff0000 == 0x80000 counter name transport_allowed return
  oifname "{underlay}" meta l4proto ipv6-icmp icmpv6 type {neighbors} return
 {extra}
 oifname "{underlay}" counter name underlay_dropped drop
}}
""")
    ports = sorted(set(int(port) for port in config.get("backendPorts", [])))
    if any(not 1 <= port <= 65535 for port in ports):
        raise ValueError("Invalid backend port")
    if ports:
        port_set = "{ " + ", ".join(str(port) for port in ports) + " }"
        trusted = [
            ipaddress.ip_address(ip) for ip in config.get("ingressAddresses", [])
        ]
        allowed = "\n".join(
            f'iifname "{tail}" {"ip" if ip.version == 4 else "ip6"} saddr {ip} return'
            for ip in trusted
        )
        external = f'iifname {{ "{underlay}", "{tail}" }}'
        published = (
            "meta l4proto tcp ct direction original ct status dnat "
            f"ct original proto-dst {port_set}"
        )
        body.append(f"""chain backend_access {{
  iifname "lo" return
  {allowed}
  counter name backend_dropped drop
}}
chain backend_input_guard {{
  type filter hook input priority 10; policy accept;
  tcp dport {port_set} jump backend_access
}}
chain backend_forward_guard {{
  type filter hook forward priority 10; policy accept;
  {external} {published} jump backend_access
  {external} ct direction original tcp dport {port_set} jump backend_access
}}
""")
    return name, f"table inet {name} {{\n" + "\n".join(body) + "\n}\n"


def install(config):
    """Atomic replacement never introduces a fail-open stop/start window."""
    name, text = guard_rules(config)
    subprocess.run(
        ["nft", "-f", "-"],
        input=f"destroy table inet {name}\n" + text,
        text=True,
        check=True,
        timeout=10,
    )
    if config["mode"] == "client":
        local_routes(
            config.get("localNetworks", []),
            config.get("tunneledDnsServers", []),
        )


def main():
    """There is intentionally no automatic shutdown removal of these guards."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config")
    parser.add_argument("--local-routes-only", action="store_true")
    parser.add_argument("--network", action="append", default=[])
    parser.add_argument("--ip-command", default="ip")
    args = parser.parse_args()
    if args.local_routes_only:
        document = (
            json.loads(Path(args.config).read_text(encoding="utf-8"))
            if args.config
            else {}
        )
        networks = document.get("localNetworks", []) if args.config else args.network
        dns_servers = document.get("tunneledDnsServers", [])
        print(json.dumps(local_routes(networks, dns_servers, args.ip_command)))
    else:
        if not args.config or args.network:
            parser.error(
                "Guard installation requires --config; --network is for local-routes-only"
            )
        install(json.loads(Path(args.config).read_text(encoding="utf-8")))


if __name__ == "__main__":
    main()
