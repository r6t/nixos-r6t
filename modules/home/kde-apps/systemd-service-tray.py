#!/usr/bin/env python3
# pylint: disable=invalid-name,missing-function-docstring,missing-class-docstring
# D-Bus method/signal names are PascalCase by protocol convention (SNI spec).
# Unused signal handler args (iface, invalidated, job_id, x, y …) are fixed
# by the dbus-python decorator signatures and cannot be renamed or removed.
"""StatusNotifierItem tray control for a systemd system or user unit."""

import argparse
import os
import signal
import sys

import dbus  # pylint: disable=import-error
import dbus.mainloop.glib  # pylint: disable=import-error
import dbus.service  # pylint: disable=import-error
from gi.repository import GLib  # pylint: disable=import-error

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------
SYSTEMD_DEST = "org.freedesktop.systemd1"
SYSTEMD_PATH = "/org/freedesktop/systemd1"

SNI_IFACE = "org.kde.StatusNotifierItem"
SNW_DEST = "org.kde.StatusNotifierWatcher"
SNW_PATH = "/StatusNotifierWatcher"

# ---------------------------------------------------------------------------
# SNI D-Bus service object
# ---------------------------------------------------------------------------
SNI_INTROSPECT_XML = """
<!DOCTYPE node PUBLIC
  "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
  "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
<node>
  <interface name="org.kde.StatusNotifierItem">
    <property name="Id"              type="s" access="read"/>
    <property name="Category"        type="s" access="read"/>
    <property name="Status"          type="s" access="read"/>
    <property name="Title"           type="s" access="read"/>
    <property name="IconName"        type="s" access="read"/>
    <property name="AttentionIconName" type="s" access="read"/>
    <property name="ToolTip"         type="(sa(iiay)ss)" access="read"/>
    <property name="Menu"            type="o" access="read"/>
    <method name="Activate">
      <arg direction="in" type="i" name="x"/>
      <arg direction="in" type="i" name="y"/>
    </method>
    <method name="SecondaryActivate">
      <arg direction="in" type="i" name="x"/>
      <arg direction="in" type="i" name="y"/>
    </method>
    <method name="ContextMenu">
      <arg direction="in" type="i" name="x"/>
      <arg direction="in" type="i" name="y"/>
    </method>
    <signal name="NewStatus">
      <arg type="s" name="status"/>
    </signal>
    <signal name="NewIcon"/>
    <signal name="NewToolTip"/>
  </interface>
</node>
"""


# pylint: disable-next=too-many-instance-attributes
class SystemdTrayItem(dbus.service.Object):
    # pylint: disable-next=too-many-arguments,too-many-positional-arguments
    def __init__(self, bus, path, systemd_bus, item_id, unit_name, title, icon_prefix):
        super().__init__(bus, path)
        self._session_bus = bus
        self._systemd_bus = systemd_bus
        self._item_id = item_id
        self._unit_name = unit_name
        self._unit_path = None
        self._title = title
        self._icon_inactive = icon_prefix
        self._icon_active = f"{icon_prefix}-active"
        self._icon_attention = f"{icon_prefix}-attention"
        self._active_state = "unknown"
        self._refresh_state()
        self._subscribe_systemd()

    def _log(self, message):
        print(f"[{self._item_id}-tray] {message}", file=sys.stderr)

    # -----------------------------------------------------------------------
    # State helpers
    # -----------------------------------------------------------------------

    def _refresh_state(self):
        """Read ActiveState from the selected systemd manager."""
        try:
            manager = self._systemd_bus.get_object(SYSTEMD_DEST, SYSTEMD_PATH)
            # LoadUnit ensures the unit object exists even when inactive
            unit_path = manager.LoadUnit(
                self._unit_name,
                dbus_interface=f"{SYSTEMD_DEST}.Manager",
            )
            self._unit_path = str(unit_path)
            unit = self._systemd_bus.get_object(SYSTEMD_DEST, str(unit_path))
            props = dbus.Interface(unit, "org.freedesktop.DBus.Properties")
            state = str(props.Get(f"{SYSTEMD_DEST}.Unit", "ActiveState"))
            self._set_state(state)
        except dbus.DBusException as e:
            self._log(f"state refresh error: {e}")
            self._set_state("unknown")

    def _set_state(self, state):
        if state == self._active_state:
            return
        self._active_state = state
        self.NewStatus(self._sni_status())
        self.NewIcon()
        self.NewToolTip()

    def _sni_status(self):
        """Map systemd ActiveState -> SNI Status string.

        Active   — service running, icon shown at full brightness in main tray.
        NeedsAttention — transitioning (start/stop), draws attention briefly.
        Passive  — stopped/unknown; KDE dims and moves to overflow. The item
                   is still reachable via the tray's show-hidden chevron, and
                   the user can pin it to the main row via tray preferences.
        """
        if self._active_state == "active":
            return "Active"
        if self._active_state in ("activating", "deactivating"):
            return "NeedsAttention"
        return "Passive"

    def _tooltip_text(self):
        labels = {
            "active": f"{self._title} running - click to stop",
            "activating": f"{self._title} starting...",
            "deactivating": f"{self._title} stopping...",
            "inactive": f"{self._title} stopped - click to start",
            "failed": f"{self._title} failed - click to restart",
            "unknown": f"{self._title} state unknown",
        }
        return labels.get(self._active_state, f"{self._title}: {self._active_state}")

    # -----------------------------------------------------------------------
    # Systemd signal subscription
    # -----------------------------------------------------------------------

    def _subscribe_systemd(self):
        """Subscribe to PropertiesChanged on the selected systemd bus."""
        try:
            manager = self._systemd_bus.get_object(SYSTEMD_DEST, SYSTEMD_PATH)
            manager.Subscribe(dbus_interface=f"{SYSTEMD_DEST}.Manager")
        except dbus.DBusException:
            pass  # already subscribed or not needed

        if self._unit_path is not None:
            self._systemd_bus.add_signal_receiver(
                handler_function=self._on_props_changed,
                signal_name="PropertiesChanged",
                dbus_interface="org.freedesktop.DBus.Properties",
                bus_name=SYSTEMD_DEST,
                path=self._unit_path,
            )
        # Also catch unit-not-yet-loaded case: listen for UnitNew/JobRemoved
        self._systemd_bus.add_signal_receiver(
            handler_function=self._on_job_removed,
            signal_name="JobRemoved",
            dbus_interface=f"{SYSTEMD_DEST}.Manager",
            bus_name=SYSTEMD_DEST,
            path=SYSTEMD_PATH,
        )

    def _on_props_changed(
        self, iface, changed, invalidated
    ):  # pylint: disable=unused-argument
        if "ActiveState" in changed:
            self._set_state(str(changed["ActiveState"]))

    def _on_job_removed(
        self, job_id, job_path, unit_name, result
    ):  # pylint: disable=unused-argument
        if unit_name == self._unit_name:
            self._refresh_state()

    # -----------------------------------------------------------------------
    # Toggle action
    # -----------------------------------------------------------------------

    def _toggle(self):
        try:
            manager = self._systemd_bus.get_object(SYSTEMD_DEST, SYSTEMD_PATH)
            iface = f"{SYSTEMD_DEST}.Manager"
            if self._active_state in ("active", "activating"):
                manager.StopUnit(self._unit_name, "replace", dbus_interface=iface)
            else:
                manager.StartUnit(self._unit_name, "replace", dbus_interface=iface)
        except dbus.DBusException as e:
            self._log(f"toggle error: {e}")

    # -----------------------------------------------------------------------
    # org.kde.StatusNotifierItem properties (via GetAll / introspection)
    # -----------------------------------------------------------------------

    @dbus.service.method(
        "org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v"
    )
    def Get(self, interface, prop):
        return self.GetAll(interface)[prop]

    @dbus.service.method(
        "org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}"
    )
    def GetAll(self, interface):  # pylint: disable=unused-argument
        if self._active_state == "active":
            icon_name = self._icon_active
        elif self._active_state in ("activating", "deactivating"):
            icon_name = self._icon_attention
        else:
            icon_name = self._icon_inactive
        return {
            "Id": dbus.String(self._item_id),
            "Category": dbus.String("ApplicationStatus"),
            "Status": dbus.String(self._sni_status()),
            "Title": dbus.String(self._title),
            "IconName": dbus.String(icon_name),
            "AttentionIconName": dbus.String(self._icon_attention),
            "ToolTip": dbus.Struct(
                (
                    dbus.String(""),  # icon name for tooltip (unused)
                    dbus.Array([], signature="(iiay)"),  # icon pixmap
                    dbus.String(self._title),
                    dbus.String(self._tooltip_text()),  # body
                ),
                signature="(sa(iiay)ss)",
            ),
            "Menu": dbus.ObjectPath("/NO_DBUSMENU"),
        }

    @dbus.service.method("org.freedesktop.DBus.Introspectable", out_signature="s")
    def Introspect(self):
        return SNI_INTROSPECT_XML

    # -----------------------------------------------------------------------
    # org.kde.StatusNotifierItem methods
    # -----------------------------------------------------------------------

    @dbus.service.method(SNI_IFACE, in_signature="ii")
    def Activate(self, x, y):  # pylint: disable=unused-argument
        self._toggle()

    @dbus.service.method(SNI_IFACE, in_signature="ii")
    def SecondaryActivate(self, x, y):  # pylint: disable=unused-argument
        self._toggle()

    @dbus.service.method(SNI_IFACE, in_signature="ii")
    def ContextMenu(self, x, y):  # pylint: disable=unused-argument
        # No dbusmenu implemented — left/right click both toggle
        self._toggle()

    # -----------------------------------------------------------------------
    # org.kde.StatusNotifierItem signals
    # -----------------------------------------------------------------------

    @dbus.service.signal(SNI_IFACE, signature="s")
    def NewStatus(self, status):
        pass

    @dbus.service.signal(SNI_IFACE)
    def NewIcon(self):
        pass

    @dbus.service.signal(SNI_IFACE)
    def NewToolTip(self):
        pass


# ---------------------------------------------------------------------------
# Entrypoint
# ---------------------------------------------------------------------------


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--id", required=True)
    parser.add_argument("--unit", required=True)
    parser.add_argument("--scope", choices=("system", "user"), default="system")
    parser.add_argument("--title", required=True)
    parser.add_argument("--icon-prefix", required=True)
    args = parser.parse_args()

    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)

    session_bus = dbus.SessionBus()
    systemd_bus = session_bus if args.scope == "user" else dbus.SystemBus()

    # Claim a unique well-known name on the session bus.
    # SNI spec: bus name must be org.kde.StatusNotifierItem-<pid>-<n>
    pid = os.getpid()
    bus_name_str = f"org.kde.StatusNotifierItem-{pid}-1"
    item_path = "/StatusNotifierItem"

    # These objects must stay alive for the duration of the process:
    # bus_name holds the D-Bus name reservation; item owns the object path.
    # Store in a list so pylint doesn't flag them as unused variables.
    _keep_alive = [
        dbus.service.BusName(bus_name_str, bus=session_bus),
        SystemdTrayItem(
            session_bus,
            item_path,
            systemd_bus,
            args.id,
            args.unit,
            args.title,
            args.icon_prefix,
        ),
    ]

    # Register with the StatusNotifierWatcher
    try:
        watcher = session_bus.get_object(SNW_DEST, SNW_PATH)
        watcher.RegisterStatusNotifierItem(
            bus_name_str,
            dbus_interface="org.kde.StatusNotifierWatcher",
        )
    except dbus.DBusException as e:
        print(f"[{args.id}-tray] could not register with watcher: {e}", file=sys.stderr)
        sys.exit(1)

    loop = GLib.MainLoop()
    signal.signal(signal.SIGTERM, lambda *_: loop.quit())
    signal.signal(signal.SIGINT, lambda *_: loop.quit())

    print(f"[{args.id}-tray] registered as {bus_name_str}", flush=True)
    loop.run()


if __name__ == "__main__":
    main()
