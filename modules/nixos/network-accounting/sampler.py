"""Narrow privileged sampler: fixed accounting tables, no listening socket."""

# pylint: disable=too-many-locals

import argparse
import json
import os
import subprocess
import time
from pathlib import Path

from rules import LAN_TABLE, TABLE, rules


def nft(*args, input_text=None):
    """Invoke nft without a shell or caller-supplied command text."""
    return subprocess.run(
        ["nft", *args],
        input=input_text,
        capture_output=True,
        text=True,
        check=True,
        timeout=10,
    ).stdout


def remove_tables():
    """Own only these two counter tables; leave persistent history available."""
    nft(
        "-f",
        "-",
        input_text=f"destroy table inet {TABLE}\ndestroy table netdev {LAN_TABLE}\n",
    )


def sample(config):
    """Initialize once, retaining kernel state on subsequent service invocations."""
    text, fingerprint = rules(config)
    families = [("inet", TABLE)]
    if config["role"] in ("router", "gateway"):
        families.append(("netdev", LAN_TABLE))
    tables = []
    replace = False
    for family, name in families:
        try:
            entries = json.loads(nft("-j", "list", "table", family, name))["nftables"]
            definition = next(row["table"] for row in entries if "table" in row)
            replace |= definition.get("comment") != fingerprint
            tables.extend(entries)
        except subprocess.CalledProcessError as exc:
            # Distinguish absent tables from netlink/permission failures.
            if "No such file" not in exc.stderr:
                raise
            replace = True
    if replace:
        deletions = f"destroy table inet {TABLE}\ndestroy table netdev {LAN_TABLE}\n"
        nft("-f", "-", input_text=deletions + text)
        tables = []
        for family, name in families:
            tables.extend(
                json.loads(nft("-j", "list", "table", family, name))["nftables"]
            )
    flowtables = json.loads(nft("-j", "list", "flowtables"))["nftables"]
    result = {
        "timestamp": time.time(),
        "boot_id": Path("/proc/sys/kernel/random/boot_id")
        .read_text(encoding="utf-8")
        .strip(),
        "nftables": tables,
        "flow_offload": any("flowtable" in row for row in flowtables),
    }
    if config["role"] == "gateway":
        result["wireguard"] = []
        result["wireguard_ok"] = False
        try:
            transfers = subprocess.check_output(
                ["wg", "show", config["uplinkInterface"], "transfer"],
                text=True,
                stderr=subprocess.DEVNULL,
                timeout=5,
            )
            handshakes = subprocess.check_output(
                ["wg", "show", config["uplinkInterface"], "latest-handshakes"],
                text=True,
                stderr=subprocess.DEVNULL,
                timeout=5,
            )
            latest = dict(line.split() for line in handshakes.splitlines())
            for line in transfers.splitlines():
                peer, received, sent = line.split()
                result["wireguard"].append(
                    {
                        "peer": peer[:12],
                        "received": int(received),
                        "sent": int(sent),
                        "handshake": int(latest.get(peer, 0)),
                    }
                )
            result["wireguard_ok"] = True
        except subprocess.SubprocessError:
            # Continue sampling the dataplane while a tunnel is down.
            pass
    return result


def main():
    """Publish atomically; a failed invocation leaves the last snapshot stale."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--remove", action="store_true")
    args = parser.parse_args()
    if args.remove:
        remove_tables()
        return
    result = sample(json.loads(Path(args.config).read_text(encoding="utf-8")))
    target = Path(args.output)
    temporary = target.with_suffix(".tmp")
    temporary.write_text(json.dumps(result), encoding="utf-8")
    os.chmod(temporary, 0o644)
    os.replace(temporary, target)


if __name__ == "__main__":
    main()
