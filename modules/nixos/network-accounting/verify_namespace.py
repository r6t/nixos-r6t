"""Exercise real NAT/accounting in disposable user/network namespaces.

Run with --remote HOST on an existing management host with nft and ip installed.
The remote command is unprivileged and changes only its new network namespaces.
"""

# Children deliberately live across several test phases and are reaped in finally.
# pylint: disable=consider-using-with,too-many-locals,too-many-statements
# The SSH payload deliberately carries its own namespace and packet harness.
# pylint: disable=duplicate-code

import argparse
import json
import shlex
import subprocess
import time
from pathlib import Path

CONFIG = {
    "role": "gateway",
    "lanInterface": "lan0",
    "uplinkInterface": "wan0",
    "tailnetInterface": "tailscale0",
    "lanCidr": "10.23.0.0/24",
    "maxKeys": 16,
    "maxClients": 32,
    "interval": 15,
    "knownClients": {},
    "addressAnnotations": {},
}


def inside(helpers):
    """Real short UDP flows, including a MAC change at the same IPv4 address."""
    children = []
    import sys  # pylint: disable=import-outside-toplevel
    import types  # pylint: disable=import-outside-toplevel

    for name, source in helpers.items():
        module = types.ModuleType(name)
        sys.modules[name] = module
        exec(source, module.__dict__)  # pylint: disable=exec-used

    def run(*args, data=None):
        result = subprocess.run(
            args, input=data, capture_output=True, text=True, check=False, timeout=15
        )
        if result.returncode:
            raise RuntimeError(f"{args}: {result.stderr}")
        return result.stdout

    def namespace():
        child = subprocess.Popen(["unshare", "--net", "sleep", "90"])
        children.append(child)
        for _ in range(100):
            if (
                Path(f"/proc/{child.pid}/ns/net").readlink()
                != Path("/proc/self/ns/net").readlink()
            ):
                return child.pid
            time.sleep(0.01)
        raise RuntimeError("Child namespace did not start")

    def ns(pid, *args):
        return run("nsenter", f"--net=/proc/{pid}/ns/net", *args)

    def link(device, peer, pid, local, remote):
        run("ip", "link", "add", device, "type", "veth", "peer", "name", peer)
        run("ip", "addr", "add", local, "dev", device)
        run("ip", "link", "set", device, "up")
        run("ip", "link", "set", peer, "netns", str(pid))
        ns(pid, "ip", "addr", "add", remote, "dev", peer)
        ns(pid, "ip", "link", "set", peer, "up")
        ns(pid, "ip", "link", "set", "lo", "up")

    def echo(pid, ip, port):
        code = (
            "import socket; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); "
            f"s.settimeout(10); s.bind(({ip!r},{port})); "
            "d,a=s.recvfrom(2048); s.sendto(d,a)"
        )
        child = subprocess.Popen(
            ["nsenter", f"--net=/proc/{pid}/ns/net", "python3", "-c", code]
        )
        children.append(child)
        time.sleep(0.15)
        return child

    def send(pid, ip, port, expect_reply=True):
        code = (
            "import socket; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); "
            f"s.settimeout(5); s.sendto(b'x'*100,({ip!r},{port}));"
        )
        if expect_reply:
            code += " assert s.recv(2048)==b'x'*100"
        ns(pid, "python3", "-c", code)

    def counters():
        output = []
        for family, name in (
            ("inet", "network_accounting"),
            ("netdev", "network_accounting_lan"),
        ):
            output.extend(
                json.loads(run("nft", "-j", "list", "table", family, name))["nftables"]
            )
        return output

    def value(rows, meter, mac=None):
        for row in rows:
            if row.get("set", {}).get("name") == meter:
                for elem in row["set"].get("elem", []):
                    entry = elem["elem"]
                    if mac is None or entry["val"]["concat"][0] == mac:
                        return entry["counter"]
        return {"bytes": 0, "packets": 0}

    try:
        run(
            "sysctl",
            "-q",
            "-w",
            "net.ipv6.conf.all.disable_ipv6=1",
            "net.ipv6.conf.default.disable_ipv6=1",
        )
        lan, wan, tail = namespace(), namespace(), namespace()
        link("lan0", "client0", lan, "10.23.0.1/24", "10.23.0.2/24")
        link("wan0", "server0", wan, "198.51.100.1/24", "198.51.100.2/24")
        link("tailscale0", "peer0", tail, "100.64.0.1/24", "100.64.0.2/24")
        ns(lan, "ip", "link", "set", "client0", "address", "02:00:00:00:00:01")
        ns(lan, "ip", "route", "add", "default", "via", "10.23.0.1")
        ns(tail, "ip", "route", "add", "default", "via", "100.64.0.1")
        run("sysctl", "-q", "-w", "net.ipv4.ip_forward=1")
        sampler = sys.modules["sampler"]
        sampler.sample(CONFIG)  # Exercise initialization with no existing tables.
        run(
            "nft",
            "-f",
            "-",
            data="""
table ip test_nat {
 chain post { type nat hook postrouting priority 100; oifname "wan0" masquerade; }
}
table inet test_filter {
 chain forward { type filter hook forward priority 0; udp dport 26001 drop; }
}
""",
        )
        echo(wan, "198.51.100.2", 26000)
        send(lan, "198.51.100.2", 26000)
        first = counters()
        assert value(first, "lan_up")["bytes"] == 128, first
        down = value(first, "lan_down")
        assert down["bytes"] - 14 * down["packets"] == 128, first
        sampled = sampler.sample(CONFIG)
        repeated = sampler.sample(CONFIG)
        assert [
            row["table"]["handle"] for row in sampled["nftables"] if "table" in row
        ] == [
            row["table"]["handle"] for row in repeated["nftables"] if "table" in row
        ], "Sampler restart recreated accounting tables"
        store = sys.modules["collector"].Store(":memory:", CONFIG, sampled["timestamp"])
        store.traffic(sampled, {})
        measured = store.db.execute(
            "SELECT sum(value) FROM counters WHERE path='lan_vpn' "
            "AND direction='up' AND client!='unattributed'"
        ).fetchone()[0]
        assert measured == 128, measured
        store.db.close()
        echo(wan, "198.51.100.2", 26000)
        send(tail, "198.51.100.2", 26000)
        second = counters()
        assert value(second, "exit_up4")["bytes"] == 128, second
        assert value(second, "exit_down4")["bytes"] == 128, second
        send(lan, "198.51.100.2", 26001, expect_reply=False)
        assert value(counters(), "lan_up")["bytes"] == 128
        # A new MAC uses the same address without a userspace mapping update.
        ns(lan, "ip", "link", "set", "client0", "address", "02:00:00:00:00:02")
        ns(lan, "ip", "neigh", "flush", "dev", "client0")
        run("ip", "neigh", "flush", "dev", "lan0")
        echo(wan, "198.51.100.2", 26000)
        send(lan, "198.51.100.2", 26000)
        final = counters()
        for mac in ("02:00:00:00:00:01", "02:00:00:00:00:02"):
            assert value(final, "lan_up", mac)["bytes"] == 128, final
            item = value(final, "lan_down", mac)
            assert item["bytes"] - 14 * item["packets"] == 128, final
        # Router-local WAN traffic must not appear as a forwarded LAN client.
        echo(wan, "198.51.100.2", 26000)
        run(
            "python3",
            "-c",
            "import socket; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); "
            "s.settimeout(5); s.sendto(b'x'*100,('198.51.100.2',26000)); "
            "assert s.recv(2048)==b'x'*100",
        )
        assert value(counters(), "lan_up", "02:00:00:00:00:02")["bytes"] == 128
        own = next(
            row["counter"]
            for row in counters()
            if row.get("counter", {}).get("name") == "local_up"
        )
        assert own["bytes"] == 128, own
        # Exhaust the bounded sets; forwarding must still work and overflow be counted.
        for suffix in range(3, 19):
            ns(
                lan,
                "ip",
                "link",
                "set",
                "client0",
                "address",
                f"02:00:00:00:00:{suffix:02x}",
            )
            ns(lan, "ip", "neigh", "flush", "dev", "client0")
            run("ip", "neigh", "flush", "dev", "lan0")
            echo(wan, "198.51.100.2", 26000)
            send(lan, "198.51.100.2", 26000)
        overflow = next(
            row["counter"]
            for row in counters()
            if row.get("counter", {}).get("name") == "overflow_lan_up"
        )
        assert overflow["bytes"] == 256, overflow
        sampler.remove_tables()
        remaining = json.loads(run("nft", "-j", "list", "tables"))["nftables"]
        assert not any(
            row.get("table", {}).get("name", "").startswith("network_accounting")
            for row in remaining
        )
        print(
            "PASS: short flows, upload/download NAT, Ethernet normalization, "
            "tailnet separation, firewall drops, IP reuse, router-local exclusion, "
            "sampler idempotency/cleanup, real JSON parsing, bounded-set overflow"
        )
    finally:
        for child in reversed(children):
            if child.poll() is None:
                child.terminate()
            child.wait(timeout=5)


def main():
    """Send this test through an existing SSH management connection."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--remote", required=True)
    args = parser.parse_args()
    source = (
        Path(__file__)
        .read_text(encoding="utf-8")
        .rsplit('\nif __name__ == "__main__":', 1)[0]
    )
    helpers = {
        name: Path(__file__).with_name(f"{name}.py").read_text(encoding="utf-8")
        for name in ("rules", "sampler", "collector")
    }
    source += f"\ninside({helpers!r})\n"
    command = "unshare --user --map-root-user --net python3 -c " + shlex.quote(
        "import sys; exec(sys.stdin.read())"
    )
    subprocess.run(
        [
            "ssh",
            "-o",
            "BatchMode=yes",
            "-o",
            "StrictHostKeyChecking=yes",
            "-o",
            "UpdateHostKeys=no",
            args.remote,
            command,
        ],
        input=source,
        text=True,
        check=True,
        timeout=90,
    )


if __name__ == "__main__":
    main()
