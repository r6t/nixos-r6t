"""Resolve required canonical exits after enrollment and follow ephemeral replacements."""

import argparse
import ipaddress
import json
import os
import re
import subprocess
import time
from pathlib import Path


def read_status(*flags):
    """Only public node metadata is read; preferences may contain private keys."""
    result = subprocess.run(
        ["tailscale", "status", "--json", *flags],
        capture_output=True,
        text=True,
        check=False,
        timeout=5,
    )
    if result.returncode not in (0, 1) or not result.stdout.strip().startswith("{"):
        raise RuntimeError("Cannot read Tailscale status")
    return json.loads(result.stdout)


def exit_peer(state, name):
    """Requested HostName is insufficient: require an exact assigned DNS name."""
    if not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", name):
        raise ValueError("Required exit must be one canonical DNS label")
    if state.get("BackendState") != "Running":
        raise RuntimeError("Tailnet is not running")
    candidates = [
        peer
        for peer in (state.get("Peer") or {}).values()
        if peer.get("DNSName", "").split(".", 1)[0].lower() == name
    ]
    if len(candidates) != 1:
        raise RuntimeError("Required canonical exit is missing or ambiguous")
    peer = candidates[0]
    if not peer.get("ID") or not peer.get("ExitNodeOption") or not peer.get("Online"):
        raise RuntimeError("Required exit is not online and approved for exit use")
    addresses = [ipaddress.ip_address(ip) for ip in peer.get("TailscaleIPs", [])]
    if not addresses:
        raise RuntimeError("Required exit has no tailnet address")
    primary = next((ip for ip in addresses if ip.version == 4), addresses[0])
    return {
        "id": peer["ID"],
        "ip": str(primary),
        "ips": [str(ip) for ip in addresses],
        "name": name,
    }


def select_exit(name, state, run_command=None):
    """Use the resolved IP, not a hostname on a fresh node without a peer map."""
    peer = exit_peer(state, name)
    selected = state.get("ExitNodeStatus") or {}
    if selected.get("ID") != peer["id"]:
        runner = run_command or subprocess.run
        runner(
            [
                "tailscale",
                "set",
                f"--exit-node={peer['ip']}",
                "--exit-node-allow-lan-access=false",
            ],
            check=True,
            timeout=5,
        )
    return peer


def reconcile(name, backup=None):
    """Prefer the canonical exit; use the declared backup only while it is down.

    Never clear an unavailable exit into a direct-ISP fallback: whichever name
    is selected must resolve to an online, approved exit peer or readiness
    fails closed. Selection returns to the canonical exit automatically once
    it reappears, because every tick re-resolves it first.
    """
    state = read_status()
    try:
        peer = select_exit(name, state)
        selected_name = name
    except (RuntimeError, ValueError):
        if not backup:
            raise
        peer = select_exit(backup, state)
        selected_name = backup
    state = read_status()
    selected = state.get("ExitNodeStatus") or {}
    # The selected-exit online flag lags path establishment by minutes; the
    # persistent underlay guard keeps egress fail-closed regardless.
    if state.get("BackendState") != "Running" or selected.get("ID") != peer["id"]:
        raise RuntimeError("Required exit selection has not become ready")
    return {**peer, "selected": selected_name}


def apply_dns_routes(config, peer, run_command=None):
    """Pin tunnel-only DNS servers to the selected exit in the main table.

    The guard reserves their main-table lookup (priority 5100), so these host
    routes beat Tailscale's CGNAT capture while the underlay drop rules still
    apply. An unavailable exit leaves the routes pointing at the last selected
    peer and DNS fails closed until a later reconcile succeeds.
    """
    servers = config.get("tunneledDnsServers") or []
    if not servers:
        return
    runner = run_command or subprocess.run
    peers = [ipaddress.ip_address(ip) for ip in peer.get("ips") or []]
    for server in servers:
        address = ipaddress.ip_address(server)
        gateway = next((ip for ip in peers if ip.version == address.version), None)
        if gateway is None:
            raise RuntimeError(f"Selected exit has no address for {server}")
        runner(
            [
                "ip",
                f"-{address.version}",
                "route",
                "replace",
                f"{server}/{32 if address.version == 4 else 128}",
                "via",
                str(gateway),
                "dev",
                config["tailnetInterface"],
                "table",
                "main",
            ],
            capture_output=True,
            text=True,
            check=True,
            timeout=5,
        )


def main():
    """One bounded reconciliation; systemd retries while workloads remain guarded."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", required=True)
    parser.add_argument("--status-file", required=True)
    args = parser.parse_args()
    config = json.loads(Path(args.config).read_text(encoding="utf-8"))
    record = {
        "timestamp": time.time(),
        "expected_exit": config["exitNode"],
        "ready": False,
    }
    try:
        peer = reconcile(config["exitNode"], config.get("backupExitNode"))
        apply_dns_routes(config, peer)
        record.update(peer)
        record["ready"] = True
    except (ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        record["error"] = str(exc)
    target = Path(args.status_file)
    temporary = target.with_suffix(".tmp")
    temporary.write_text(json.dumps(record), encoding="utf-8")
    os.replace(temporary, target)
    print(json.dumps(record), flush=True)
    if not record["ready"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
