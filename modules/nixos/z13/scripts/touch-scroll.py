#!/usr/bin/env python3
# pylint: disable=invalid-name,missing-function-docstring,duplicate-code,import-error
"""Two-finger touch scrolling and hold-to-right-click for the Z13 touchscreen.

Reads the ELAN9008 touchscreen and detects two-finger vertical swipes, then
injects wheel events through a virtual relative mouse device. A stationary
two-finger hold opens a context menu at the touch point — KDE Wayland has no
native touch right-click. Single-finger input is never consumed.

The virtual device exposes only REL axes and mouse buttons, so libinput
classifies it as an ordinary mouse; no custom input classification rules are
needed. Pointer placement for the context menu clamps to the layout origin
with a large relative move, then moves to the touch point in logical pixels
and right-clicks. The clamp targets the whole layout origin, so a context-menu
click lands offset when an external display sits left of or above the internal
panel — acceptable, since that only applies while docked (desktop posture).
"""

import json
import logging
import select
import subprocess
import sys
import time

from evdev import InputDevice, UInput, ecodes, list_devices

log = logging.getLogger("z13-touch-scroll")
logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")

TOUCHSCREEN_NAME = "ELAN9008"
HOLD_SECONDS = 0.65  # stationary time before the context menu fires
HOLD_MOVE = 25  # touch units of travel that cancel a pending hold
SCROLL_STEP = 90  # touch units of two-finger travel per wheel step
WHEEL_NOTCHES = 2  # wheel notches emitted per step
CLAMP_PX = -100000  # relative move that pins the pointer to the layout origin


def find_touchscreen():
    """The ELAN9008 multitouch interface (ABS_MT_SLOT), not the stylus or the
    single-touch fallback interfaces the same device exposes."""
    for path in list_devices():
        try:
            dev = InputDevice(path)
        except (OSError, PermissionError):
            continue
        caps = dev.capabilities(verbose=False)
        abs_axes = dict(caps.get(ecodes.EV_ABS, []))
        if ecodes.ABS_MT_SLOT not in abs_axes:
            continue
        if ecodes.ABS_MT_POSITION_X not in abs_axes:
            continue
        if ecodes.ABS_MT_POSITION_Y not in abs_axes:
            continue
        if TOUCHSCREEN_NAME not in dev.name or "Stylus" in dev.name:
            continue
        return dev, abs_axes
    return None, None


def internal_display():
    """(rotation, scale, logical_w, logical_h) of the internal panel.

    KScreen rotation values: 1 none, 2 left, 4 inverted, 8 right. Logical size
    is the current mode size divided by the output scale."""
    try:
        result = subprocess.run(
            ["kscreen-doctor", "-j"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        for output in json.loads(result.stdout).get("outputs", []):
            if output.get("name", "").startswith("eDP") and output.get("enabled"):
                size = output.get("size", {})
                scale = output.get("scale") or 1.0
                return (
                    output.get("rotation", 1),
                    scale,
                    round(size.get("width", 2560) / scale),
                    round(size.get("height", 1600) / scale),
                )
    except (OSError, ValueError, KeyError, TypeError, subprocess.TimeoutExpired):
        pass
    return None


def to_logical(touch_x, touch_y, max_x, max_y, display):
    """Touchscreen ABS coordinates -> logical pixels on the rotated panel."""
    rotation, _, w, h = display
    nx, ny = touch_x / max_x, touch_y / max_y
    if rotation == 2:  # left
        return round((1 - ny) * h), round(nx * w)
    if rotation == 4:  # inverted
        return round((1 - nx) * w), round((1 - ny) * h)
    if rotation == 8:  # right
        return round(ny * h), round((1 - nx) * w)
    return round(nx * w), round(ny * h)


def emit_context_menu(state, ui, max_x, max_y):
    display = internal_display()
    if display is None:
        log.warning("hold: skipped, internal display state unavailable")
        return
    xs = [p[0] for p in state["positions"].values() if p[0] is not None]
    ys = [p[1] for p in state["positions"].values() if p[1] is not None]
    if not xs or not ys:
        return
    px, py = to_logical(sum(xs) / len(xs), sum(ys) / len(ys), max_x, max_y, display)
    # Pin the pointer to the layout origin, then move to the target.
    ui.write(ecodes.EV_REL, ecodes.REL_X, CLAMP_PX)
    ui.write(ecodes.EV_REL, ecodes.REL_Y, CLAMP_PX)
    ui.syn()
    time.sleep(0.05)
    ui.write(ecodes.EV_REL, ecodes.REL_X, px)
    ui.write(ecodes.EV_REL, ecodes.REL_Y, py)
    ui.syn()
    time.sleep(0.05)
    ui.write(ecodes.EV_KEY, ecodes.BTN_RIGHT, 1)
    ui.syn()
    time.sleep(0.05)
    ui.write(ecodes.EV_KEY, ecodes.BTN_RIGHT, 0)
    ui.syn()
    log.info("hold: right-click at %d,%d", px, py)


def new_state():
    return {
        "positions": {},  # slot -> [x, y]
        "origins": {},  # slot -> (x, y) at touch-down
        "slot": 0,
        "active": 0,  # finger count at the last report
        "ref_y": None,  # two-finger scroll anchor
        "last_trigger": 0,  # scroll accumulator in touch units
        "hold_armed": False,
        "hold_emitted": False,
        "hold_started": 0.0,
    }


def handle_event(state, event):
    # pylint: disable=too-many-return-statements,too-many-branches
    """Apply one evdev event; return True when a full report was seen."""
    if event.type == ecodes.EV_SYN and event.code == ecodes.SYN_DROPPED:
        state["positions"].clear()
        state["origins"].clear()
        state["hold_armed"] = False
        return False

    if event.type != ecodes.EV_ABS:
        return event.type == ecodes.EV_SYN and event.code == ecodes.SYN_REPORT

    if event.code == ecodes.ABS_MT_SLOT:
        state["slot"] = event.value
        return False

    slot = state["slot"]

    if event.code == ecodes.ABS_MT_TRACKING_ID:
        if event.value == -1:
            state["positions"].pop(slot, None)
            state["origins"].pop(slot, None)
            state["hold_armed"] = False
        else:
            state["positions"][slot] = [None, None]
            if len(state["positions"]) == 2:
                state["hold_armed"] = True
                state["hold_emitted"] = False
                state["hold_started"] = time.monotonic()
            else:
                state["hold_armed"] = False
        return False

    if slot not in state["positions"]:
        return False

    if event.code == ecodes.ABS_MT_POSITION_X:
        state["positions"][slot][0] = event.value
    elif event.code == ecodes.ABS_MT_POSITION_Y:
        state["positions"][slot][1] = event.value
    else:
        return False

    # Cancel the pending hold if either finger travels too far.
    point = state["positions"][slot]
    if None not in point:
        origin = state["origins"].get(slot)
        if origin is None:
            state["origins"][slot] = tuple(point)
        elif (
            abs(point[0] - origin[0]) > HOLD_MOVE
            or abs(point[1] - origin[1]) > HOLD_MOVE
        ):
            state["hold_armed"] = False

    return False


def emit_scrolls(state, ui):
    active = {
        slot: point[1]
        for slot, point in state["positions"].items()
        if point[1] is not None
    }
    # A finger landing or lifting shifts the average; re-anchor instead of
    # emitting a spurious scroll.
    if len(active) != state["active"]:
        state["active"] = len(active)
        state["ref_y"] = None
    if len(active) != 2:
        state["ref_y"] = None
        return
    avg = sum(active.values()) / len(active)
    if state["ref_y"] is None:
        state["ref_y"] = avg
        state["last_trigger"] = 0
    delta = avg - state["ref_y"]
    while delta - state["last_trigger"] > SCROLL_STEP:
        state["last_trigger"] += SCROLL_STEP
        ui.write(ecodes.EV_REL, ecodes.REL_WHEEL, -WHEEL_NOTCHES)
        ui.syn()
    while state["last_trigger"] - delta > SCROLL_STEP:
        state["last_trigger"] -= SCROLL_STEP
        ui.write(ecodes.EV_REL, ecodes.REL_WHEEL, WHEEL_NOTCHES)
        ui.syn()


def check_hold(state, ui, max_x, max_y):
    if (
        state["hold_armed"]
        and not state["hold_emitted"]
        and len(state["positions"]) == 2
        and len(state["origins"]) == 2
        and time.monotonic() - state["hold_started"] >= HOLD_SECONDS
    ):
        state["hold_emitted"] = True
        emit_context_menu(state, ui, max_x, max_y)


def main():
    dev, abs_axes = find_touchscreen()
    if dev is None:
        log.error("touchscreen %s not found or not readable", TOUCHSCREEN_NAME)
        sys.exit(1)
    max_x = abs_axes[ecodes.ABS_MT_POSITION_X].max
    max_y = abs_axes[ecodes.ABS_MT_POSITION_Y].max

    with UInput(
        events={
            ecodes.EV_REL: [ecodes.REL_WHEEL, ecodes.REL_X, ecodes.REL_Y],
            ecodes.EV_KEY: [ecodes.BTN_LEFT, ecodes.BTN_RIGHT],
        },
        name="z13-touch-actions",
    ) as ui:
        log.info("%s (%s) max=%dx%d", dev.name, dev.path, max_x, max_y)

        state = new_state()
        while True:
            # Wake on a timer only while a hold is pending; otherwise sleep
            # until the next touch event.
            pending_hold = state["hold_armed"] and not state["hold_emitted"]
            ready, _, _ = select.select(
                [dev.fd], [], [], 0.05 if pending_hold else None
            )
            if ready:
                for event in dev.read():
                    if handle_event(state, event):
                        emit_scrolls(state, ui)
            check_hold(state, ui, max_x, max_y)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
