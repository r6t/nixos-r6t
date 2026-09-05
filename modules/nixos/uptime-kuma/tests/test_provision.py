"""Tests for authoritative Uptime Kuma reconciliation."""

# pylint: disable=missing-class-docstring,missing-function-docstring,too-many-return-statements

from __future__ import annotations

import importlib.util
import json
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest.mock import Mock, patch


class SocketIOError(Exception):
    """Stand-in for python-socketio exceptions."""


sys.modules.setdefault(
    "socketio",
    types.SimpleNamespace(
        Client=Mock,
        exceptions=types.SimpleNamespace(SocketIOError=SocketIOError),
    ),
)

PROVISION_PATH = Path(__file__).resolve().parents[1] / "provision.py"
SPEC = importlib.util.spec_from_file_location("uptime_kuma_provision", PROVISION_PATH)
assert SPEC is not None and SPEC.loader is not None
provision = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(provision)


class FakeKumaClient:
    """Small in-memory model of the Socket.IO events used by the provisioner."""

    def __init__(self) -> None:
        self.info = {"version": "2.5.3"}
        self._notifications = {
            1: {
                "id": 1,
                "name": "Old Matrix",
                "active": True,
                "isDefault": False,
                "config": '{"type":"matrix"}',
            }
        }
        self.monitors = {
            1: {
                "id": 1,
                "name": "Keep",
                "type": "http",
                "url": "https://old.invalid",
                "active": True,
                "notificationIDList": {},
            },
            2: {
                "id": 2,
                "name": "Remove",
                "type": "http",
                "url": "https://remove.invalid",
                "active": True,
                "notificationIDList": {},
            },
        }

    def connect(self):
        return None

    def authenticate(self, _username, _password):
        return None

    def disconnect(self):
        return None

    @property
    def notifications(self):
        return list(self._notifications.values())

    def refresh_notifications(self):
        return self.notifications

    def refresh_monitors(self):
        return self.monitors

    def call(self, event, data=None):
        if event == "addNotification":
            payload, notification_id = data
            identifier = notification_id or max(self._notifications, default=0) + 1
            self._notifications[identifier] = {
                "id": identifier,
                "name": payload["name"],
                "active": True,
                "isDefault": payload["isDefault"],
                "config": json.dumps(payload),
            }
            return {"ok": True, "id": identifier}
        if event == "deleteNotification":
            self._notifications.pop(data)
            return {"ok": True}
        if event == "add":
            identifier = max(self.monitors, default=0) + 1
            self.monitors[identifier] = {"id": identifier, **data}
            return {"ok": True, "msg": "Added Successfully."}
        if event == "editMonitor":
            payload = data
            identifier = payload["id"]
            self.monitors[identifier] = {"id": identifier, **payload}
            return {"ok": True}
        if event == "deleteMonitor":
            identifier, _delete_monitor_data = data
            self.monitors.pop(identifier)
            return {"ok": True}
        if event == "getMonitor":
            return {"ok": True, "monitor": self.monitors[data]}
        if event in {"pauseMonitor", "resumeMonitor"}:
            self.monitors[data]["active"] = event == "resumeMonitor"
            return {"ok": True}
        raise AssertionError((event, data))


def monitor(name: str, url: str) -> dict:
    return {
        "name": name,
        "type": "http",
        "url": url,
        "hostname": "",
        "description": "",
        "interval": 60,
        "retryInterval": 60,
        "maxRetries": 0,
        "resendInterval": 0,
        "timeout": 48,
        "acceptedStatusCodes": ["200-299"],
        "maxRedirects": 10,
        "ignoreTls": False,
        "expiryNotification": False,
        "domainExpiryNotification": False,
        "active": True,
        "notifications": ["matrix"],
    }


class ProvisionTest(unittest.TestCase):
    def test_call_without_data_emits_no_socketio_argument(self) -> None:
        client = provision.KumaClient.__new__(provision.KumaClient)
        client.timeout = 15
        client.socket = Mock()
        client.socket.call.return_value = {"ok": True}

        client.call("needSetup")

        client.socket.call.assert_called_once_with("needSetup", timeout=15)

    def test_authoritative_reconciliation_preserves_matching_monitor_id(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            token_file = Path(temporary_directory) / "notification-matrix"
            token_file.write_text("secret-token\n", encoding="utf-8")
            config = {
                "api": {"usernameFile": None, "passwordFile": None},
                "authoritative": True,
                "notifications": [
                    {
                        "key": "matrix",
                        "name": "Matrix",
                        "active": True,
                        "isDefault": True,
                        "homeserverUrl": "https://matrix.example",
                        "roomId": "!monitoring:example",
                        "accessTokenCredential": "notification-matrix",
                    }
                ],
                "monitors": [monitor("Keep", "https://keep.example/ready")],
            }
            client = FakeKumaClient()

            with patch.dict(
                provision.os.environ,
                {"CREDENTIALS_DIRECTORY": temporary_directory},
            ):
                notification_ids, notification_names = (
                    provision.reconcile_notifications(
                        client,
                        config["notifications"],
                        dry_run=False,
                    )
                )
                monitor_names = provision.reconcile_monitors(
                    client,
                    config["monitors"],
                    notification_ids,
                    dry_run=False,
                )
                provision.prune(
                    client,
                    monitor_names,
                    notification_names,
                    dry_run=False,
                )
                provision.verify(
                    client,
                    config,
                    notification_ids,
                    enforce_authoritative=True,
                )

        self.assertEqual(set(client.monitors), {1})
        self.assertEqual(client.monitors[1]["url"], "https://keep.example/ready")
        self.assertEqual(client.monitors[1]["notificationIDList"], {"2": True})
        self.assertEqual(
            {value["name"] for value in client.notifications},
            {"Matrix"},
        )

    def test_duplicate_monitor_names_fail_closed(self) -> None:
        with self.assertRaisesRegex(provision.ProvisionError, "duplicate.*monitor"):
            provision.unique_by_name(
                [{"name": "Duplicate"}, {"name": "Duplicate"}],
                "monitor",
            )

    def test_failed_verification_does_not_prune_existing_state(self) -> None:
        class NonConvergingClient(FakeKumaClient):
            def call(self, event, data=None):
                if event == "editMonitor":
                    return {"ok": True}
                return super().call(event, data)

        with tempfile.TemporaryDirectory() as temporary_directory:
            token_file = Path(temporary_directory) / "notification-matrix"
            token_file.write_text("secret-token\n", encoding="utf-8")
            config = {
                "api": {
                    "url": "http://127.0.0.1:3001",
                    "username": None,
                    "passwordCredential": "",
                },
                "authoritative": True,
                "expectedVersion": "2.5.3",
                "notifications": [
                    {
                        "key": "matrix",
                        "name": "Matrix",
                        "isDefault": True,
                        "homeserverUrl": "https://matrix.example",
                        "roomId": "!monitoring:example",
                        "accessTokenCredential": "notification-matrix",
                    }
                ],
                "monitors": [monitor("Keep", "https://keep.example/ready")],
            }
            client = NonConvergingClient()

            with (
                patch.dict(
                    provision.os.environ,
                    {"CREDENTIALS_DIRECTORY": temporary_directory},
                ),
                patch.object(provision, "KumaClient", return_value=client),
                self.assertRaisesRegex(provision.ProvisionError, "verification failed"),
            ):
                provision.provision(config, dry_run=False)

        self.assertIn(2, client.monitors)
        self.assertIn("Old Matrix", {value["name"] for value in client.notifications})


if __name__ == "__main__":
    unittest.main()
