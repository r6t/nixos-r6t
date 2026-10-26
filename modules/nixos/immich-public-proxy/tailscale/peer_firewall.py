"""Tailscale adapter: refresh fail-closed nft sets from authenticated peer metadata."""

import argparse
import ipaddress
import json
import re
import subprocess


def peer_addresses(status, name, required_tag=None):
    """Only the exact canonical peer in this tailnet can populate the sets."""
    if status.get("BackendState") != "Running":
        return [], []
    suffix = (status.get("CurrentTailnet") or {}).get("MagicDNSSuffix") or status.get(
        "MagicDNSSuffix"
    )
    if not suffix or not suffix.endswith(".ts.net"):
        return [], []
    expected = f"{name}.{suffix}".lower()
    peers = [
        peer
        for peer in (status.get("Peer") or {}).values()
        if peer.get("DNSName", "").rstrip(".").lower() == expected
    ]
    if len(peers) != 1:
        return [], []
    peer = peers[0]
    if peer.get("Expired") or (
        required_tag and required_tag not in peer.get("Tags", [])
    ):
        return [], []
    addresses = {4: [], 6: []}
    for value in peer.get("TailscaleIPs", []):
        address = ipaddress.ip_address(value)
        network = "100.64.0.0/10" if address.version == 4 else "fd7a:115c:a1e0::/48"
        if address not in ipaddress.ip_network(network):
            raise ValueError("Peer advertised a non-tailnet address")
        addresses[address.version].append(str(address))
    return sorted(set(addresses[4])), sorted(set(addresses[6]))


def rules(table, addresses):
    """Flush and refill both sets in one nft transaction, retaining all chains."""
    if not re.fullmatch("[a-z_]+", table):
        raise ValueError("Invalid nft table name")
    lines = []
    for version, values in zip((4, 6), addresses):
        lines.append(f"flush set inet {table} peer{version}")
        if values:
            # Parse again at this trust boundary; never interpolate API strings.
            parsed = [str(ipaddress.ip_address(value)) for value in values]
            if any(ipaddress.ip_address(value).version != version for value in parsed):
                raise ValueError("Address family mismatch")
            lines.append(
                f"add element inet {table} peer{version} {{ " + ", ".join(parsed) + " }"
            )
    return "\n".join(lines) + "\n"


def main():
    """An unavailable daemon clears permissions; nft failures fail the unit."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--peer", required=True)
    parser.add_argument("--tag")
    parser.add_argument("--table", required=True)
    args = parser.parse_args()
    addresses = ([], [])
    try:
        result = subprocess.run(
            ["tailscale", "status", "--json"],
            check=True,
            capture_output=True,
            text=True,
            timeout=5,
        )
        addresses = peer_addresses(json.loads(result.stdout), args.peer, args.tag)
    except (subprocess.SubprocessError, ValueError, OSError, TypeError, AttributeError):
        # No API response data (which can include credentials/errors) is logged.
        print("Tailnet peer unavailable; clearing sharing permissions")
    subprocess.run(
        ["nft", "-f", "-"],
        input=rules(args.table, addresses),
        check=True,
        text=True,
        timeout=5,
    )


if __name__ == "__main__":
    main()
