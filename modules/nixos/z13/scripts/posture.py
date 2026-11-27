#!/usr/bin/env python3
# pylint: disable=missing-function-docstring,duplicate-code,import-error
"""Z13 posture daemon: virtual tablet-mode switch, per-posture scale, OSK gating.

The GZ302 firmware advertises a SW_TABLET_MODE switch over WMI but never emits
it, so Plasma's "rotate only in tablet mode" policy has nothing to gate on.
This daemon detects the real posture and publishes it as a virtual uinput
switch, then applies the per-posture display policy:

  desktop  external display connected (any non-eDP/DSI DRM connector)
  laptop   keyboard folio attached (USB 0b05:1a30)
  tablet   neither

KWin's on-screen keyboard is gated to TouchOnly in tablet posture and Off
otherwise, so it never pops while the physical folio keyboard is attached.

Runs as a user systemd service and talks to KWin/KScreen over the session bus.
A slow sysfs poll is used instead of netlink uevents for simplicity; the only
subprocesses fire on actual posture changes, plus a periodic scale re-assert
that recovers from KScreen re-applying its own stored config.
"""

import argparse
import json
import logging
import subprocess
import sys
import time
from pathlib import Path

from evdev import UInput, ecodes

log = logging.getLogger("z13-posture")
logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")

POLL_SECONDS = 2
SCALE_VERIFY_SECONDS = 60

FOLIO_VID = "0b05"
FOLIO_PID = "1a30"
POSTURE_DESKTOP = "desktop"
POSTURE_LAPTOP = "laptop"
POSTURE_TABLET = "tablet"

# org.kde.kwin.VirtualKeyboard property `mode`: 0 = Off, 1 = TouchOnly.
OSK_OFF = 0
OSK_TOUCH_ONLY = 1


def folio_attached():
    for dev in Path("/sys/bus/usb/devices").glob("*-*"):
        try:
            if (dev / "idVendor").read_text().strip() != FOLIO_VID:
                continue
            if (dev / "idProduct").read_text().strip() != FOLIO_PID:
                continue
            return True
        except (FileNotFoundError, OSError):
            continue
    return False


def external_display_connected():
    for conn in Path("/sys/class/drm").glob("card*-*"):
        name = conn.name.rsplit("-", 1)[-1]
        if "eDP" in name or "DSI" in name:
            continue
        try:
            if (conn / "status").read_text().strip() == "connected":
                return True
        except (FileNotFoundError, OSError):
            continue
    return False


def detect_posture():
    if external_display_connected():
        return POSTURE_DESKTOP
    if folio_attached():
        return POSTURE_LAPTOP
    return POSTURE_TABLET


def kscreen_outputs():
    """Enabled outputs from the KScreen daemon, or None when unavailable."""
    try:
        result = subprocess.run(
            ["kscreen-doctor", "-j"],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
        if result.returncode != 0:
            return None
        return json.loads(result.stdout).get("outputs", [])
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return None


def current_scale(output_name):
    for output in kscreen_outputs() or []:
        if output.get("name") == output_name and output.get("enabled"):
            return output.get("scale")
    return None


def apply_scale(output_name, scale):
    subprocess.run(
        ["kscreen-doctor", f"output.{output_name}.scale.{scale}"],
        capture_output=True,
        timeout=15,
        check=False,
    )


def set_osk_mode(mode):
    """org.kde.kwin.VirtualKeyboard.mode: 0 Off, 1 TouchOnly."""
    subprocess.run(
        [
            "gdbus",
            "call",
            "--session",
            "--dest",
            "org.kde.KWin",
            "--object-path",
            "/VirtualKeyboard",
            "--method",
            "org.freedesktop.DBus.Properties.Set",
            "org.kde.kwin.VirtualKeyboard",
            "mode",
            f"<{mode}>",
        ],
        capture_output=True,
        timeout=10,
        check=False,
    )


def restart_osk():
    """The keyboard caches output geometry and scale at startup, so after a
    scale change it must be killed to re-read the panel layout. KWin respawns
    the input method only on a crash exit: SIGKILL, never SIGTERM, because
    plasma-keyboard exits cleanly on SIGTERM and KWin then leaves it dead."""
    # Fire-and-forget: the process is detached on purpose, so pylint's
    # consider-using-with does not apply. A failure here must never take the
    # posture daemon down — the OSK just keeps its stale geometry until the
    # next posture change.
    try:
        subprocess.Popen(  # pylint: disable=consider-using-with
            ["sh", "-c", "sleep 2; pkill -KILL -u $(id -u) -x plasma-keyboard"],
            start_new_session=True,
        )
    except OSError as exc:
        log.warning("OSK restart skipped: %s", exc)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", default="eDP-1")
    parser.add_argument("--tablet-scale", default="1.75")
    parser.add_argument("--laptop-scale", default="1.5")
    args = parser.parse_args()

    with UInput(
        events={ecodes.EV_SW: [ecodes.SW_TABLET_MODE]},
        name="z13-tablet-switch",
    ) as ui:
        log.info("virtual tablet-mode switch up")

        current = None
        last_verify = 0.0
        while True:
            posture = detect_posture()
            if posture != current:
                log.info("posture %s -> %s", current, posture)
                tablet = posture == POSTURE_TABLET
                ui.write(ecodes.EV_SW, ecodes.SW_TABLET_MODE, 1 if tablet else 0)
                ui.syn()
                scale = args.tablet_scale if tablet else args.laptop_scale
                apply_scale(args.output, scale)
                set_osk_mode(OSK_TOUCH_ONLY if tablet else OSK_OFF)
                restart_osk()
                current = posture
                last_verify = time.monotonic()
            elif time.monotonic() - last_verify >= SCALE_VERIFY_SECONDS:
                # Recover from KScreen re-applying its own stored config, and
                # from a race with session startup on the first apply.
                tablet = current == POSTURE_TABLET
                want = args.tablet_scale if tablet else args.laptop_scale
                if current_scale(args.output) != float(want):
                    log.info("re-asserting scale %s", want)
                    apply_scale(args.output, want)
                set_osk_mode(OSK_TOUCH_ONLY if tablet else OSK_OFF)
                last_verify = time.monotonic()
            time.sleep(POLL_SECONDS)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
