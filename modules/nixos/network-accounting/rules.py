"""Counter-only nftables observation points; never supply forwarding verdicts."""

# pylint: disable=too-many-locals

import hashlib
import ipaddress
import json
import re

TABLE = "network_accounting"
LAN_TABLE = "network_accounting_lan"
MARK = 0x10000000


def rules(config):
    """Measure accepted routed bytes before SNAT, and resolved LAN recipients."""
    role = config["role"]
    lan = config["lanInterface"]
    wan = config["uplinkInterface"]
    tail = config["tailnetInterface"]
    for interface in (lan, wan, tail):
        if not re.fullmatch(r"[a-zA-Z0-9_.-]{1,15}", interface):
            raise ValueError("Invalid interface name")
    ipaddress.IPv4Network(config["lanCidr"], strict=False)
    size = int(config["maxKeys"])
    if not 16 <= size <= 16384:
        raise ValueError("Invalid accounting-key limit")
    # Keep existing tables across firewall reloads. This fingerprint distinguishes
    # intentionally changed observation points from an idempotent service restart.
    shape = {
        key: config[key]
        for key in (
            "role",
            "lanInterface",
            "uplinkInterface",
            "tailnetInterface",
            "lanCidr",
            "maxKeys",
        )
    }
    fingerprint = hashlib.sha256(
        # Bump the schema when changing the observation contract.
        json.dumps({"schema": 3, **shape}, sort_keys=True).encode()
    ).hexdigest()[:16]
    sets = []
    chains = []

    def meter(name, datatype):
        sets.append(
            f"set {name} {{ type {datatype}; flags dynamic,timeout; "
            f"timeout 24h; size {size}; counter; }}"
        )
        sets.append(f"counter overflow_{name} {{ }}")

    def count(name, expression):
        # A full dynamic set breaks this rule, then reaches the overflow counter.
        # return only exits this counter chain; it does not accept a firewall drop.
        return f"update @{name} {{ {expression} counter }} return\n counter name overflow_{name};\n"

    forward = []
    if role in ("router", "gateway"):
        meter("lan_up", "ether_addr . ipv4_addr")
        chains.append(
            f"chain lan_up_count {{ {count('lan_up', 'ether saddr . ip saddr')} }}"
        )
        forward += [
            f'iifname "{lan}" oifname "{wan}" meta nfproto ipv4 jump lan_up_count',
            f'iifname "{wan}" oifname "{lan}" meta nfproto ipv4 '
            f"meta mark set meta mark | {MARK}",
        ]
        for direction, hook, interface_match in (
            ("up", "output", "oifname"),
            ("down", "input", "iifname"),
        ):
            sets.append(f"counter local_{direction} {{ }}")
            chains.append(
                f"chain local_{direction}_hook {{ type filter hook {hook} priority 50; "
                f'policy accept; {interface_match} "{wan}" counter name local_{direction}; }}'
            )
    if role == "gateway":
        for version, address_type in (
            (4, "ipv4_addr"),
            (6, "ipv6_addr"),
        ):
            proto = "ip" if version == 4 else "ip6"
            for direction, incoming, outgoing, address in (
                ("up", tail, wan, "saddr"),
                ("down", wan, tail, "daddr"),
            ):
                name = f"exit_{direction}{version}"
                meter(name, address_type)
                chains.append(
                    f"chain {name}_count {{ {count(name, f'{proto} {address}')} }}"
                )
                forward.append(
                    f'iifname "{incoming}" oifname "{outgoing}" '
                    f'meta nfproto {"ipv4" if version == 4 else "ipv6"} jump {name}_count'
                )
    chains.append(
        "chain forward_count { type filter hook forward priority 50; policy accept;\n"
        + "\n".join(forward)
        + "\n}"
    )
    if role in ("gateway", "endpoint"):
        for version, address_type in ((4, "ipv4_addr"), (6, "ipv6_addr")):
            proto = "ip" if version == 4 else "ip6"
            for direction, hook, iface_match, address in (
                ("down", "input", "iifname", "saddr"),
                ("up", "output", "oifname", "daddr"),
            ):
                name = f"peer_{direction}{version}"
                meter(name, address_type)
                chains.append(
                    f"chain {name}_count {{ {count(name, f'{proto} {address}')} }}"
                )
                chains.append(
                    f"chain {name}_hook {{ type filter hook {hook} priority 50; "
                    f'policy accept; {iface_match} "{tail}" '
                    f'meta nfproto {"ipv4" if version == 4 else "ipv6"} '
                    f"jump {name}_count; }}"
                )
    result = (
        f'table inet {TABLE} {{ comment "{fingerprint}";\n'
        + "\n".join(sets + chains)
        + "\n}\n"
    )
    if role in ("router", "gateway"):
        result += f"""table netdev {LAN_TABLE} {{
 comment "{fingerprint}";
 set lan_down {{ type ether_addr . ipv4_addr; flags dynamic,timeout;
 timeout 24h; size {size}; counter; }}
 counter overflow_lan_down {{ }}
 chain count_down {{
  meta mark set meta mark & {0xFFFFFFFF ^ MARK}
  {count('lan_down', 'ether daddr . ip daddr')}
 }}
 chain egress_count {{ type filter hook egress device "{lan}" priority 50; policy accept;
  meta mark & {MARK} != 0 jump count_down
 }}
}}
"""
    return result, fingerprint
