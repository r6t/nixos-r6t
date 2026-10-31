"""Bounded enrollment and departure for disposable Tailscale clients."""

import argparse
import json
import re
import subprocess
import time
from pathlib import Path

from required_exit import read_status


def instance_hostname(config):
    """Prefer the instance seed over the shared image's hostname."""
    name = config["hostname"]
    if config.get("seed"):
        text = Path(config["seed"]).read_text(encoding="utf-8")
        match = re.search(
            r"^local-hostname:\s*[\"']?([a-zA-Z0-9.-]+)[\"']?\s*$", text, re.M
        )
        if not match:
            raise ValueError("No valid local-hostname in the instance seed")
        name = match[1]
    if not re.fullmatch(r"[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?", name):
        raise ValueError("Instance hostname must be one DNS label")
    return name.lower()


def status():
    """The CLI returns status 1 for legitimate unauthenticated states."""
    return read_status("--peers=false")


def canonical_name(state):
    """HostName is requested identity; DNSName is the actually assigned name."""
    return (state.get("Self") or {}).get("DNSName", "").split(".", 1)[0].lower()


def enrollment_flags(config, name):
    """Reject exit-node flags and a competing seed identity or broad LAN access."""
    flags = []
    for flag in config["flags"]:
        if flag.startswith("--hostname="):
            if flag.split("=", 1)[1].lower() != name:
                raise ValueError("Configured hostname conflicts with the instance seed")
        elif flag.startswith("--exit-node="):
            raise ValueError(
                "Required exits must use mine.tailscale.egress.exitNode, "
                "never --exit-node= in up flags"
            )
        elif flag.startswith("--exit-node-allow-lan-access="):
            if flag != "--exit-node-allow-lan-access=false":
                raise ValueError(
                    "Managed ephemeral sessions do not permit broad LAN access"
                )
        else:
            flags.append(flag)
    return flags


def running_flags(flags, state):
    """Tags belong to the enrolled identity, not mutable `tailscale set` prefs."""
    mutable = []
    for flag in flags:
        if flag.startswith("--advertise-tags="):
            expected = {tag.lower() for tag in flag.split("=", 1)[1].split(",") if tag}
            actual = set((state.get("Self") or {}).get("Tags") or [])
            if expected != actual:
                raise ValueError(
                    "Running Tailscale tags differ; explicit reauthentication is required"
                )
        else:
            mutable.append(flag)
    return mutable


def enroll(config, timeout=90):
    """Join with the final name; required exits are selected post-join by required_exit.py.

    Persisted state can still report Running after the control plane has
    deauthorized the machine key, so a join only counts once it stays
    Running without an auth URL. A later NeedsLogin/auth-URL flip retries
    the enrollment with the managed key instead of leaving a half-joined
    node that peers can never see.
    """
    name = instance_hostname(config)
    if config.get("seed"):
        subprocess.run(["hostname", name], check=True, timeout=5)
    flags = enrollment_flags(config, name)
    deadline = time.monotonic() + timeout
    while True:
        try:
            state = status()
        except (RuntimeError, subprocess.SubprocessError, ValueError):
            if time.monotonic() >= deadline:
                raise RuntimeError("Tailscale daemon did not become ready") from None
            time.sleep(1)
            continue
        authorized = state.get("BackendState") == "Running" and not state.get("AuthURL")
        attempt_flags = running_flags(flags, state) if authorized else flags
        command = [
            "tailscale",
            "set" if authorized else "up",
            f"--hostname={name}",
            *attempt_flags,
        ]
        if not authorized:
            command.append(f"--auth-key=file:{config['auth_key_file']}")
            if config.get("managed_exit"):
                # Explicitly clear stale prefs during reauthentication, behind the
                # required-workload guard. The required exit is re-selected by
                # required_exit.py once the replacement peer is visible.
                command += ["--exit-node=", "--exit-node-allow-lan-access=false"]
        elif config.get("managed_exit"):
            command.append("--exit-node-allow-lan-access=false")
        subprocess.run(command, check=True, timeout=60)
        stable = 0
        while time.monotonic() < deadline:
            state = status()
            if (
                state.get("BackendState") == "Running"
                and not state.get("AuthURL")
                and canonical_name(state) == name
            ):
                stable += 1
                if stable >= 10:
                    print(f"Tailscale ready with canonical name {name}", flush=True)
                    return
            else:
                break
            time.sleep(1)
        if time.monotonic() >= deadline:
            raise RuntimeError(f"Tailscale did not acquire canonical DNS name {name}")


def logout():
    """Keep failures visible; down alone does not remove an ephemeral node."""
    for attempt in range(3):
        try:
            if status().get("BackendState") == "NeedsLogin":
                return
            subprocess.run(["tailscale", "logout"], check=True, timeout=15)
            if status().get("BackendState") == "NeedsLogin":
                print("Ephemeral Tailscale session logged out", flush=True)
                return
        except (RuntimeError, subprocess.SubprocessError, ValueError):
            if attempt == 2:
                raise
        time.sleep(attempt + 1)
    raise RuntimeError("Tailscale logout did not reach NeedsLogin")


def main():
    """Run a session operation without ever reading the enrollment key ourselves."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["up", "logout"])
    parser.add_argument("--config")
    args = parser.parse_args()
    if args.operation == "logout":
        logout()
    else:
        enroll(json.loads(Path(args.config).read_text(encoding="utf-8")))


if __name__ == "__main__":
    main()
