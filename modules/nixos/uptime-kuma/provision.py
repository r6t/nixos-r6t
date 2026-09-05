"""Reconcile declarative Uptime Kuma state through its local Socket.IO API."""

# pylint: disable=import-error,too-many-instance-attributes

from __future__ import annotations

import argparse
import json
import os
import sys
import threading
import time
from pathlib import Path
from typing import Any

import socketio


class ProvisionError(RuntimeError):
    """Raised when Kuma cannot be reconciled safely."""


class KumaClient:
    """Minimal synchronous client for the Kuma API used by this reconciler."""

    def __init__(self, url: str, timeout: int = 15) -> None:
        self.url = url
        self.timeout = timeout
        self.socket = socketio.Client(
            logger=False,
            engineio_logger=False,
            reconnection=False,
        )
        self.auto_login = threading.Event()
        self.monitor_event = threading.Event()
        self.notification_event = threading.Event()
        self.info_event = threading.Event()
        self.monitors: dict[str, dict[str, Any]] | None = None
        self.notifications: list[dict[str, Any]] | None = None
        self.info: dict[str, Any] | None = None

        self.socket.on("autoLogin", self._on_auto_login)
        self.socket.on("monitorList", self._on_monitor_list)
        self.socket.on("notificationList", self._on_notification_list)
        self.socket.on("info", self._on_info)

    def _on_auto_login(self) -> None:
        self.auto_login.set()

    def _on_monitor_list(self, value: dict[str, dict[str, Any]]) -> None:
        self.monitors = value
        self.monitor_event.set()

    def _on_notification_list(self, value: list[dict[str, Any]]) -> None:
        self.notifications = value
        self.notification_event.set()

    def _on_info(self, value: dict[str, Any]) -> None:
        if value.get("version"):
            self.info = value
            self.info_event.set()

    def connect(self) -> None:
        """Connect after waiting for the local Kuma service to become ready."""
        last_error: Exception | None = None
        for _attempt in range(60):
            try:
                self.socket.connect(
                    f"{self.url}/socket.io/",
                    wait_timeout=self.timeout,
                )
                return
            except (OSError, socketio.exceptions.ConnectionError) as error:
                last_error = error
                time.sleep(1)
        raise ProvisionError("timed out waiting for Uptime Kuma") from last_error

    def disconnect(self) -> None:
        """Disconnect an active Socket.IO session."""
        if self.socket.connected:
            self.socket.disconnect()

    def call(self, event: str, data: Any = None) -> Any:
        """Call one Socket.IO event and normalize transport/API failures."""
        try:
            if data is None:
                result = self.socket.call(event, timeout=self.timeout)
            else:
                result = self.socket.call(event, data=data, timeout=self.timeout)
        except socketio.exceptions.TimeoutError as error:
            raise ProvisionError(f"Uptime Kuma timed out handling {event}") from error
        if isinstance(result, dict) and result.get("ok") is False:
            message = result.get("msg", "request failed")
            raise ProvisionError(f"Uptime Kuma rejected {event}: {message}")
        return result

    def authenticate(self, username: str | None, password: str | None) -> None:
        """Authenticate or require Kuma's configured auth-disabled auto-login."""
        if self.call("needSetup"):
            raise ProvisionError("Uptime Kuma requires initial account setup")

        if username is None:
            if not self.auto_login.wait(self.timeout):
                raise ProvisionError(
                    "Uptime Kuma authentication is enabled but no API credentials are configured"
                )
        else:
            result = self.call(
                "login",
                {"username": username, "password": password, "token": ""},
            )
            if isinstance(result, dict) and result.get("tokenRequired"):
                raise ProvisionError("Uptime Kuma two-factor login is not supported")
            if not isinstance(result, dict) or not result.get("ok"):
                raise ProvisionError("Uptime Kuma login failed")

        if not self.monitor_event.wait(self.timeout):
            raise ProvisionError("Uptime Kuma did not return its monitor list")
        if not self.notification_event.wait(self.timeout):
            raise ProvisionError("Uptime Kuma did not return its notification list")
        if not self.info_event.wait(self.timeout):
            raise ProvisionError("Uptime Kuma did not return its version")

    def refresh_monitors(self) -> dict[str, dict[str, Any]]:
        """Request and return a fresh monitor list."""
        self.monitor_event.clear()
        self.call("getMonitorList")
        if not self.monitor_event.wait(self.timeout) or self.monitors is None:
            raise ProvisionError("Uptime Kuma did not refresh its monitor list")
        return self.monitors


def read_credential(name: str) -> str:
    """Read one non-empty systemd credential without logging its value."""
    directory = os.environ.get("CREDENTIALS_DIRECTORY")
    if not directory:
        raise ProvisionError("systemd credential directory is unavailable")
    try:
        value = (Path(directory) / name).read_text(encoding="utf-8").strip()
    except OSError as error:
        raise ProvisionError(f"credential {name} is unavailable") from error
    if not value or any(character.isspace() for character in value):
        raise ProvisionError(f"credential {name} is invalid")
    return value


def unique_by_name(
    values: list[dict[str, Any]], kind: str
) -> dict[str, dict[str, Any]]:
    """Index API objects by their globally unique display name."""
    result: dict[str, dict[str, Any]] = {}
    for value in values:
        name = value.get("name")
        if not isinstance(name, str) or not name:
            raise ProvisionError(f"Uptime Kuma returned an unnamed {kind}")
        if name in result:
            raise ProvisionError(f"duplicate Uptime Kuma {kind} name: {name}")
        result[name] = value
    return result


def check_result(result: Any, event: str) -> dict[str, Any]:
    """Validate an acknowledgement that should contain an object."""
    if not isinstance(result, dict):
        raise ProvisionError(f"Uptime Kuma returned an invalid {event} response")
    if result.get("ok") is False:
        raise ProvisionError(
            f"Uptime Kuma rejected {event}: {result.get('msg', 'request failed')}"
        )
    return result


def notification_payload(value: dict[str, Any]) -> dict[str, Any]:
    """Build one Matrix notification, injecting its token at runtime."""
    return {
        "name": value["name"],
        "type": "matrix",
        "isDefault": value["isDefault"],
        "applyExisting": False,
        "homeserverUrl": value["homeserverUrl"],
        "internalRoomId": value["roomId"],
        "accessToken": read_credential(value["accessTokenCredential"]),
        "matrixUseTemplate": False,
        "matrixTemplate": "",
    }


def notification_changed(current: dict[str, Any], desired: dict[str, Any]) -> bool:
    """Compare fields managed by this module without exposing credentials."""
    try:
        config = json.loads(current.get("config", "{}"))
    except (TypeError, json.JSONDecodeError):
        return True
    managed = {
        "name",
        "type",
        "isDefault",
        "homeserverUrl",
        "internalRoomId",
        "accessToken",
        "matrixUseTemplate",
        "matrixTemplate",
    }
    current_value = {key: config.get(key) for key in managed}
    current_value["isDefault"] = bool(current.get("isDefault"))
    return current_value != {key: desired.get(key) for key in managed}


def monitor_payload(
    value: dict[str, Any], notification_ids: dict[str, int]
) -> dict[str, Any]:
    """Build a complete enough frontend payload for Kuma's add API."""
    selected = {str(notification_ids[name]): True for name in value["notifications"]}
    is_http = value["type"] == "http"
    return {
        "active": value["active"],
        "name": value["name"],
        "description": value["description"],
        "type": value["type"],
        "subtype": None,
        "parent": None,
        "url": value["url"] if is_http else "https://",
        "hostname": value["hostname"] if not is_http else None,
        "method": "GET",
        "interval": value["interval"],
        "retryInterval": value["retryInterval"],
        "resendInterval": value["resendInterval"],
        "maxretries": value["maxRetries"],
        "timeout": value["timeout"],
        "notificationIDList": selected,
        "ignoreTls": value["ignoreTls"],
        "upsideDown": False,
        "expiryNotification": False,
        "domainExpiryNotification": value["domainExpiryNotification"],
        "maxredirects": value["maxRedirects"],
        "accepted_statuscodes": value["acceptedStatusCodes"],
        "saveResponse": False,
        "saveErrorResponse": True,
        "responseMaxLength": 1024,
        "authMethod": None,
        "httpBodyEncoding": "json",
        "dns_resolve_type": "A",
        "dns_resolve_server": "",
        "packetSize": 56,
        "ping_count": 3,
        "ping_numeric": True,
        "ping_per_request_timeout": 2,
        "kafkaProducerBrokers": [],
        "kafkaProducerSaslOptions": {"mechanism": "None"},
        "rabbitmqNodes": [],
        "conditions": [],
    }


def monitor_changed(current: dict[str, Any], desired: dict[str, Any]) -> bool:
    """Compare fields managed by the module."""
    managed = {
        "name",
        "description",
        "type",
        "parent",
        "url",
        "hostname",
        "method",
        "interval",
        "retryInterval",
        "resendInterval",
        "maxretries",
        "timeout",
        "notificationIDList",
        "ignoreTls",
        "upsideDown",
        "expiryNotification",
        "domainExpiryNotification",
        "maxredirects",
        "accepted_statuscodes",
        "saveResponse",
        "saveErrorResponse",
        "responseMaxLength",
    }
    current_value = {key: current.get(key) for key in managed}
    for key in (
        "ignoreTls",
        "upsideDown",
        "expiryNotification",
        "domainExpiryNotification",
        "saveResponse",
        "saveErrorResponse",
    ):
        current_value[key] = bool(current_value[key])
    current_value["notificationIDList"] = {
        str(key): bool(selected)
        for key, selected in (current_value["notificationIDList"] or {}).items()
        if selected
    }
    return current_value != {key: desired.get(key) for key in managed}


def reconcile_notifications(
    client: KumaClient,
    desired_values: list[dict[str, Any]],
    dry_run: bool,
) -> tuple[dict[str, int], set[str]]:
    """Upsert notifications and return declarative key-to-ID mappings."""
    current_values = unique_by_name(client.notifications or [], "notification")
    notification_ids: dict[str, int] = {}
    desired_names: set[str] = set()

    for position, value in enumerate(desired_values, start=1):
        desired = notification_payload(value)
        name = desired["name"]
        desired_names.add(name)
        current = current_values.get(name)
        if current is None:
            print(f"CREATE notification {name}")
            if dry_run:
                notification_ids[value["key"]] = -position
                continue
            result = check_result(
                client.call("addNotification", (desired, None)), "addNotification"
            )
            notification_ids[value["key"]] = int(result["id"])
        else:
            notification_ids[value["key"]] = int(current["id"])
            if notification_changed(current, desired):
                print(f"UPDATE notification {name}")
                if not dry_run:
                    client.call(
                        "addNotification", (desired, notification_ids[value["key"]])
                    )
            else:
                print(f"KEEP notification {name}")

    return notification_ids, desired_names


def reconcile_monitors(
    client: KumaClient,
    desired_values: list[dict[str, Any]],
    notification_ids: dict[str, int],
    dry_run: bool,
) -> set[str]:
    """Upsert monitors while preserving IDs and history for matching names."""
    # pylint: disable=too-many-locals
    initial = list((client.monitors or {}).values())
    current_values = unique_by_name(initial, "monitor")
    desired_names: set[str] = set()

    for value in desired_values:
        desired = monitor_payload(value, notification_ids)
        name = desired["name"]
        desired_names.add(name)
        current = current_values.get(name)
        if current is None:
            print(f"CREATE monitor {name}")
            if not dry_run:
                client.call("add", desired)
            continue

        monitor_id = int(current["id"])
        full_current = check_result(client.call("getMonitor", monitor_id), "getMonitor")
        monitor = full_current.get("monitor")
        if not isinstance(monitor, dict):
            raise ProvisionError(f"Uptime Kuma returned an invalid monitor: {name}")
        if monitor_changed(monitor, desired):
            print(f"UPDATE monitor {name}")
            if not dry_run:
                edited = dict(monitor)
                edited.update(desired)
                edited["id"] = monitor_id
                client.call("editMonitor", edited)
        else:
            print(f"KEEP monitor {name}")

        is_active = bool(monitor.get("active"))
        if value["active"] != is_active:
            action = "RESUME" if value["active"] else "PAUSE"
            print(f"{action} monitor {name}")
            if not dry_run:
                event = "resumeMonitor" if value["active"] else "pauseMonitor"
                client.call(event, monitor_id)

    return desired_names


def prune(
    client: KumaClient,
    desired_monitor_names: set[str],
    desired_notification_names: set[str],
    dry_run: bool,
) -> None:
    """Delete undeclared state after all desired objects were reconciled."""
    monitors = list((client.monitors or {}).values())
    monitors.sort(key=lambda value: value.get("type") == "group")
    for monitor in monitors:
        if monitor["name"] in desired_monitor_names:
            continue
        print(f"DELETE monitor {monitor['name']}")
        if not dry_run:
            client.call("deleteMonitor", (int(monitor["id"]), False))

    for notification in client.notifications or []:
        if notification["name"] in desired_notification_names:
            continue
        print(f"DELETE notification {notification['name']}")
        if not dry_run:
            client.call("deleteNotification", int(notification["id"]))


def verify(
    client: KumaClient,
    config: dict[str, Any],
    notification_ids: dict[str, int],
    enforce_authoritative: bool,
) -> None:
    """Verify names, settings, assignments, and active state."""
    notifications = unique_by_name(client.notifications or [], "notification")
    expected_notifications = {value["name"] for value in config["notifications"]}
    actual_notifications = set(notifications)
    if enforce_authoritative and actual_notifications != expected_notifications:
        raise ProvisionError(
            "notification reconciliation did not reach authoritative state"
        )
    if not expected_notifications.issubset(actual_notifications):
        raise ProvisionError("one or more declarative notifications are missing")
    for value in config["notifications"]:
        desired = notification_payload(value)
        if notification_changed(notifications[value["name"]], desired):
            raise ProvisionError(f"notification verification failed: {value['name']}")

    monitors = unique_by_name(
        list(client.refresh_monitors().values()),
        "monitor",
    )
    expected = {value["name"] for value in config["monitors"]}
    actual = set(monitors)
    if enforce_authoritative and actual != expected:
        raise ProvisionError("monitor reconciliation did not reach authoritative state")
    if not expected.issubset(actual):
        raise ProvisionError("one or more declarative monitors are missing")
    for value in config["monitors"]:
        current = monitors[value["name"]]
        result = check_result(
            client.call("getMonitor", int(current["id"])),
            "getMonitor",
        )
        monitor = result.get("monitor")
        desired = monitor_payload(value, notification_ids)
        if not isinstance(monitor, dict) or monitor_changed(monitor, desired):
            raise ProvisionError(f"monitor verification failed: {value['name']}")
        if bool(monitor.get("active")) != value["active"]:
            raise ProvisionError(
                f"monitor active-state verification failed: {value['name']}"
            )


def provision(config: dict[str, Any], dry_run: bool) -> None:
    """Connect, authenticate, and reconcile the desired configuration."""
    api = config["api"]
    password = None
    if api["passwordCredential"]:
        password = read_credential(api["passwordCredential"])

    client = KumaClient(api["url"])
    try:
        client.connect()
        client.authenticate(api["username"], password)
        version = (client.info or {}).get("version")
        if version != config["expectedVersion"]:
            raise ProvisionError(
                f"expected Uptime Kuma {config['expectedVersion']}, found {version}"
            )

        notification_ids, notification_names = reconcile_notifications(
            client,
            config["notifications"],
            dry_run,
        )
        monitor_names = reconcile_monitors(
            client,
            config["monitors"],
            notification_ids,
            dry_run,
        )
        if not dry_run:
            verify(client, config, notification_ids, enforce_authoritative=False)
        if config["authoritative"]:
            prune(client, monitor_names, notification_names, dry_run)
            if not dry_run:
                verify(client, config, notification_ids, enforce_authoritative=True)
    finally:
        client.disconnect()


def main() -> int:
    """Run the command-line provisioner."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path)
    parser.add_argument("--dry-run", action="store_true")
    arguments = parser.parse_args()

    try:
        config = json.loads(arguments.config.read_text(encoding="utf-8"))
        provision(config, arguments.dry_run)
    except (
        OSError,
        json.JSONDecodeError,
        KeyError,
        TypeError,
        ProvisionError,
    ) as error:
        print(f"uptime-kuma-provision: {error}", file=sys.stderr)
        return 1
    print("uptime-kuma-provision: reconciliation complete")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
