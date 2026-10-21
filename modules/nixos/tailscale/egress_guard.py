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


def main():
    """There is intentionally no automatic shutdown removal of these guards."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", required=True)
    args = parser.parse_args()
    install(json.loads(Path(args.config).read_text(encoding="utf-8")))


if __name__ == "__main__":
    main()
