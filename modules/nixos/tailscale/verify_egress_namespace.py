"""Test guards with real packets in disposable user/network namespaces.

Only the new namespaces are modified; no Incus guest, daemon, or host rule changes.
The veth stand-ins exercise packet policy, not Tailscale enrollment or encryption.
"""

# Namespace/server processes are cleaned up together after all failure phases.
# pylint: disable=consider-using-with,too-many-locals,too-many-statements,too-many-branches
# The SSH payload deliberately carries its own namespace and packet harness.
# pylint: disable=duplicate-code

import argparse
import json
import shlex
import subprocess
import time
from pathlib import Path

SERVER = """
import json, selectors, socket, sys
sel = selectors.DefaultSelector()
for address in json.loads(sys.argv[1]):
    family = socket.AF_INET6 if ':' in address else socket.AF_INET
    for protocol, ports in ((socket.SOCK_DGRAM, [26000]), (socket.SOCK_STREAM, [2283, 8081])):
        for port in ports:
            sock = socket.socket(family, protocol)
            if family == socket.AF_INET6:
                sock.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.bind((address, port))
            if protocol == socket.SOCK_STREAM:
                sock.listen()
            sel.register(sock, selectors.EVENT_READ, protocol)
print('READY', flush=True)
while True:
    for key, _ in sel.select():
        if key.data == socket.SOCK_DGRAM:
            data, peer = key.fileobj.recvfrom(4096)
            key.fileobj.sendto(data, peer)
        else:
            conn, _ = key.fileobj.accept()
            with conn:
                conn.settimeout(1)
                try:
                    conn.sendall(conn.recv(4096))
                except OSError:
                    pass
"""


def inside(helper):
    """Client/gateway guards must override early ACCEPT and existing conntrack."""
    guard = {"__name__": "egress_guard"}
    exec(helper, guard)  # pylint: disable=exec-used
    install = guard["install"]
    children = []

    def run(*args, data=None):
        result = subprocess.run(
            args, input=data, capture_output=True, text=True, check=False, timeout=10
        )
        if result.returncode:
            raise RuntimeError(f"{args}: {result.stderr}")
        return result.stdout

    def namespace():
        child = subprocess.Popen(["unshare", "--net", "sleep", "120"])
        children.append(child)
        for _ in range(100):
            if (
                Path(f"/proc/{child.pid}/ns/net").readlink()
                != Path("/proc/self/ns/net").readlink()
            ):
                return child.pid
            time.sleep(0.01)
        raise RuntimeError("Namespace did not start")

    def command(pid, *args):
        return ("nsenter", f"--net=/proc/{pid}/ns/net", *args) if pid else args

    def ns(pid, *args):
        return run(*command(pid, *args))

    def link(device, pid, ipv4, ipv6):
        local, remote = ipv4
        local6, remote6 = ipv6
        peer = device + "p"
        run("ip", "link", "add", device, "type", "veth", "peer", "name", peer)
        run("ip", "link", "set", peer, "netns", str(pid))
        for owner, name, addr, addr6 in (
            (None, device, local, local6),
            (pid, peer, remote, remote6),
        ):
            ns(owner, "ip", "link", "set", name, "up")
            ns(owner, "ip", "addr", "add", addr, "dev", name)
            ns(owner, "ip", "-6", "addr", "add", addr6, "dev", name, "nodad")
        ns(pid, "ip", "link", "set", "lo", "up")
        ns(pid, "ip", "route", "add", "default", "via", local.split("/", 1)[0])
        ns(pid, "ip", "-6", "route", "add", "default", "via", local6.split("/", 1)[0])

    def server(pid):
        interfaces = json.loads(ns(pid, "ip", "-j", "addr", "show"))
        addresses = [
            addr["local"]
            for device in interfaces
            for addr in device["addr_info"]
            if addr["scope"] != "link"
        ]
        child = subprocess.Popen(
            command(pid, "python3", "-c", SERVER, json.dumps(addresses)),
            stdout=subprocess.PIPE,
            text=True,
        )
        children.append(child)
        assert child.stdout.readline().strip() == "READY", "Echo server failed"

    def probe(  # pylint: disable=too-many-arguments
        pid,
        address,
        *,
        allowed=True,
        tcp=False,
        port=None,
        bind=None,
        mark=0,
        source_port=0,
    ):
        code = f"""
import socket
family = socket.AF_INET6 if ':' in {address!r} else socket.AF_INET
sock = socket.socket(family, socket.SOCK_STREAM if {tcp!r} else socket.SOCK_DGRAM)
sock.settimeout(0.35)
if {mark}:
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_MARK, {mark})
sock.bind(({bind!r} or ('::' if family == socket.AF_INET6 else '0.0.0.0'), {source_port}))
received = False
try:
    sock.connect(({address!r}, {port or (2283 if tcp else 26000)}))
    sock.send(b'guard-test')
    received = sock.recv(4096) == b'guard-test'
except OSError:
    pass
assert received == {allowed!r}, ('unexpected reachability', {address!r}, {tcp!r}, received)
"""
        ns(pid, "python3", "-c", code)

    def route(family, address, via=None):
        args = ("ip",) + (("-6",) if family == 6 else ()) + ("route",)
        if via:
            run(*args, "replace", address, "via", via)
        else:
            run(*args, "del", address)

    def positive_counters(table, names):
        rows = json.loads(run("nft", "-j", "list", "table", "inet", table))["nftables"]
        counters = {
            row["counter"]["name"]: row["counter"]["packets"]
            for row in rows
            if "counter" in row
        }
        assert all(counters.get(name, 0) > 0 for name in names), counters

    try:
        run("ip", "link", "set", "lo", "up")
        run(
            "sysctl",
            "-q",
            "-w",
            "net.ipv4.ip_forward=1",
            "net.ipv6.conf.all.forwarding=1",
            "net.ipv4.conf.all.rp_filter=0",
        )
        under, tail, vpn, docker = (namespace() for _ in range(4))
        link(
            "eth0",
            under,
            ("192.0.2.1/24", "192.0.2.2/24"),
            ("fd23:1::1/64", "fd23:1::2/64"),
        )
        link(
            "tailscale0",
            tail,
            ("100.64.0.1/24", "100.64.0.2/24"),
            ("fd7a:115c:a1e0::1/64", "fd7a:115c:a1e0::2/64"),
        )
        link(
            "wg0",
            vpn,
            ("198.51.100.1/24", "198.51.100.2/24"),
            ("fd23:3::1/64", "fd23:3::2/64"),
        )
        link(
            "docker0",
            docker,
            ("172.20.0.1/24", "172.20.0.2/24"),
            ("fd23:4::1/64", "fd23:4::2/64"),
        )
        for device in ("eth0", "tailscale0", "wg0", "docker0"):
            run("sysctl", "-q", "-w", f"net.ipv4.conf.{device}.rp_filter=0")
        ns(tail, "ip", "addr", "add", "100.64.0.3/24", "dev", "tailscale0p")
        ns(
            tail,
            "ip",
            "-6",
            "addr",
            "add",
            "fd7a:115c:a1e0::3/64",
            "dev",
            "tailscale0p",
            "nodad",
        )
        for pid, ip4, ip6 in (
            (under, "198.18.0.2", "fd23:7::2"),
            (under, "203.0.113.2", "fd23:8::2"),
            (tail, "203.0.113.2", "fd23:8::2"),
            (vpn, "198.18.0.3", "fd23:9::2"),
        ):
            ns(pid, "ip", "addr", "add", ip4 + "/32", "dev", "lo")
            ns(pid, "ip", "-6", "addr", "add", ip6 + "/128", "dev", "lo", "nodad")
        route(4, "default", "192.0.2.2")
        route(6, "default", "fd23:1::2")
        route(4, "203.0.113.2/32", "100.64.0.2")
        route(6, "fd23:8::2/128", "fd7a:115c:a1e0::2")
        route(4, "198.18.0.3/32", "198.51.100.2")
        route(6, "fd23:9::2/128", "fd23:3::2")
        run(
            "nft",
            "-f",
            "-",
            data="""
table inet early_accept {
 chain forward { type filter hook forward priority 0; policy accept; iifname "tailscale0" accept; }
 chain input { type filter hook input priority 0; policy accept; }
}
table ip published {
 chain pre { type nat hook prerouting priority -100; iifname { "eth0", "tailscale0" } tcp dport 2284 dnat to 172.20.0.2:8081; }
}
table ip6 published {
 chain pre { type nat hook prerouting priority -100; iifname { "eth0", "tailscale0" } tcp dport 2284 dnat to [fd23:4::2]:8081; }
}
""",
        )
        for pid in (None, under, tail, vpn, docker):
            server(pid)

        # First establish underlay conntrack, then prove even that flow is blocked.
        probe(None, "198.18.0.2", source_port=40000)
        probe(None, "fd23:7::2", source_port=40000)
        client = {
            "mode": "client",
            "underlayInterface": "eth0",
            "backendPorts": [2283, 2284],
            "ingressAddresses": ["100.64.0.3", "fd7a:115c:a1e0::3"],
        }
        install(client)
        for address in ("198.18.0.2", "fd23:7::2"):
            probe(None, address, allowed=False, source_port=40000)
            probe(None, address, mark=0x80000)  # Daemon bootstrap/logout transport.
            probe(None, address, tcp=True, mark=0x80000)
            probe(None, address, tcp=True, allowed=False)
            probe(None, address, allowed=False, mark=0x40000)
            probe(docker, address, allowed=False)
        probe(None, "127.0.0.1", tcp=True)
        for local, trusted, outsider in (
            ("100.64.0.1", "100.64.0.3", "100.64.0.2"),
            ("fd7a:115c:a1e0::1", "fd7a:115c:a1e0::3", "fd7a:115c:a1e0::2"),
        ):
            for port in (2283, 2284):
                probe(tail, local, tcp=True, port=port, bind=trusted)
                probe(tail, local, tcp=True, port=port, bind=outsider, allowed=False)
        for address in ("192.0.2.1", "fd23:1::1"):
            for port in (2283, 2284):
                probe(under, address, tcp=True, port=port, allowed=False)
        for address in ("203.0.113.2", "fd23:8::2"):
            probe(None, address)
            probe(docker, address)
        route(4, "203.0.113.2/32")
        route(6, "fd23:8::2/128")
        for address in ("203.0.113.2", "fd23:8::2"):
            probe(None, address, allowed=False)
            probe(docker, address, allowed=False)
        route(4, "203.0.113.2/32", "100.64.0.2")
        route(6, "fd23:8::2/128", "fd7a:115c:a1e0::2")
        probe(None, "203.0.113.2")
        probe(docker, "fd23:8::2")
        # Reproduce a real exit-node policy: table 52 otherwise captures the
        # connected database bridge as well as the internet default route.
        for family, gateway in ((4, "100.64.0.2"), (6, "fd7a:115c:a1e0::2")):
            base = ("ip",) + (("-6",) if family == 6 else ())
            run(*base, "route", "add", "table", "52", "default", "via", gateway)
            run(*base, "rule", "add", "priority", "5270", "lookup", "52")
        probe(None, "172.20.0.2", allowed=False)
        probe(None, "fd23:4::2", allowed=False)
        local = {**client, "localNetworks": ["172.20.0.0/24", "fd23:4::/64"]}
        guard["local_routes"](local["localNetworks"])
        probe(None, "172.20.0.2")
        probe(None, "fd23:4::2")
        probe(None, "203.0.113.2")
        probe(None, "fd23:8::2")
        assert guard["local_routes"](local["localNetworks"])["added"] == 0
        # Non-default-only lookup cannot create an underlay internet fallback.
        assert (
            json.loads(run("ip", "-j", "route", "get", "203.0.113.2"))[0]["dev"]
            == "tailscale0"
        )
        guard["local_routes"]([])  # Removing the declaration removes owned rules.
        for family in (4, 6):
            base = ("ip",) + (("-6",) if family == 6 else ())
            rows = json.loads(run(*base, "-j", "rule", "show"))
            assert not any(str(row.get("protocol")) == "195" for row in rows)
            run(*base, "rule", "del", "priority", "5270", "lookup", "52")
            run(*base, "route", "flush", "table", "52")
        # A forwarded socket's forged bypass mark must never pass the guard.
        run(
            "nft",
            "-f",
            "-",
            data="""table inet forged {
 chain pre {
  type filter hook prerouting priority -50;
  iifname "docker0" meta mark set 0x80000;
 }
}
""",
        )
        probe(docker, "198.18.0.2", allowed=False)
        probe(docker, "fd23:7::2", allowed=False)
        run("nft", "delete", "table", "inet", "forged")
        positive_counters(
            "tailnet_workload_guard",
            (
                "underlay_dropped",
                "forward_dropped",
                "backend_dropped",
                "transport_allowed",
            ),
        )
        install(client)  # Atomic reload, with no stop/removal step.
        probe(None, "198.18.0.2", allowed=False)
        run("nft", "delete", "table", "inet", "tailnet_workload_guard")

        # Gateway forwarding cannot inherit an earlier Tailscale ACCEPT verdict.
        probe(tail, "198.18.0.2", source_port=40001)
        probe(tail, "fd23:7::2", source_port=40001)
        gateway = {
            "mode": "gateway",
            "underlayInterface": "eth0",
            "wireguardInterface": "wg0",
            "lanCidr": "192.0.2.0/24",
        }
        install(gateway)
        for address in ("198.18.0.2", "fd23:7::2"):
            probe(tail, address, allowed=False, source_port=40001)
            probe(None, address, allowed=False)
            probe(None, address, mark=51820)
            probe(None, address, mark=0x80000)
            probe(None, address, tcp=True, mark=0x80000)
            probe(None, address, tcp=True, mark=51820, allowed=False)
        for address in ("198.18.0.3", "fd23:9::2"):
            probe(tail, address)
            probe(None, address)
            probe(docker, address, allowed=False)
        probe(under, "198.18.0.3")
        probe(tail, "192.0.2.2", allowed=False)
        probe(tail, "fd23:1::2", allowed=False)
        route(4, "198.18.0.3/32")
        route(6, "fd23:9::2/128")
        for address in ("198.18.0.3", "fd23:9::2"):
            probe(tail, address, allowed=False)
            probe(None, address, allowed=False)
        route(4, "198.18.0.3/32", "198.51.100.2")
        route(6, "fd23:9::2/128", "fd23:3::2")
        probe(tail, "198.18.0.3")
        probe(tail, "fd23:9::2")
        positive_counters(
            "vpn_exit_guard",
            ("underlay_dropped", "forward_dropped", "transport_allowed"),
        )
        install(gateway)
        probe(tail, "198.18.0.2", allowed=False)
        print(
            "PASS: IPv4/IPv6 client and gateway fail-closed guards, existing conntrack, "
            "early ACCEPT, daemon/WireGuard marks, route loss, Docker forwarding/DNAT, "
            "Crown-only backends, connected-bridge exit exceptions, atomic reload"
        )
    finally:
        for child in reversed(children):
            if child.poll() is None:
                child.terminate()
            child.wait(timeout=5)
            if child.stdout:
                child.stdout.close()


def main():
    """Transmit source only; all mutations occur below unshare --user --net."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--remote", required=True)
    args = parser.parse_args()
    source = (
        Path(__file__)
        .read_text(encoding="utf-8")
        .rsplit('\nif __name__ == "__main__":', 1)[0]
    )
    helper = Path(__file__).with_name("egress_guard.py").read_text(encoding="utf-8")
    source += f"\ninside({helper!r})\n"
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
        timeout=120,
    )


if __name__ == "__main__":
    main()
