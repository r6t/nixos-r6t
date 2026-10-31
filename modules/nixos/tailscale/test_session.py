"""Session identity must be final before authentication."""

# pylint: disable=missing-class-docstring,missing-function-docstring
import importlib.util
import unittest
from pathlib import Path
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "session", Path(__file__).with_name("session.py")
)
session = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(session)


class SessionTest(unittest.TestCase):
    def test_status_accepts_unauthenticated_state_without_requesting_peers(self):
        with patch.object(session.subprocess, "run") as run:
            run.return_value.returncode = 1
            run.return_value.stdout = '{"BackendState":"NeedsLogin"}'
            self.assertEqual(session.status(), {"BackendState": "NeedsLogin"})
        self.assertEqual(
            run.call_args.args[0],
            ["tailscale", "status", "--json", "--peers=false"],
        )

    def test_first_authentication_has_seed_name_and_all_route_flags(self):
        config = {
            "hostname": "shared-image",
            "seed": "/seed",
            "auth_key_file": "/credential",
            "flags": [
                "--accept-dns=false",
                "--advertise-exit-node",
                "--advertise-tags=tag:exit",
            ],
        }
        joined = {
            "BackendState": "Running",
            "Self": {"DNSName": "exit-one.example.ts.net."},
        }
        with (
            patch.object(Path, "read_text", return_value="local-hostname: exit-one\n"),
            patch.object(
                session,
                "status",
                side_effect=[{"BackendState": "NeedsLogin"}] + [joined] * 10,
            ),
            patch.object(session.time, "sleep"),
            patch.object(session.subprocess, "run") as run,
        ):
            session.enroll(config)
        command = run.call_args.args[0]
        self.assertIn("--hostname=exit-one", command)
        self.assertIn("--auth-key=file:/credential", command)
        self.assertIn("--advertise-exit-node", command)
        self.assertIn("--advertise-tags=tag:exit", command)
        self.assertEqual(run.call_args_list[0].args[0], ["hostname", "exit-one"])

    def test_deauthorized_running_state_reenrolls_with_the_managed_key(self):
        half = {
            "BackendState": "Running",
            "AuthURL": "https://login.tailscale.com/a/deadbeef",
        }
        joined = {
            "BackendState": "Running",
            "Self": {"DNSName": "exit-one.example.ts.net."},
        }
        with (
            patch.object(session, "status", side_effect=[half] + [joined] * 10),
            patch.object(session.time, "sleep"),
            patch.object(session.subprocess, "run") as run,
        ):
            session.enroll(
                {
                    "hostname": "exit-one",
                    "auth_key_file": "/credential",
                    "flags": ["--accept-dns=false"],
                }
            )
        command = run.call_args_list[0].args[0]
        self.assertEqual(command[1], "up")
        self.assertIn("--auth-key=file:/credential", command)

    def test_post_enrollment_deauthorization_retries_with_the_managed_key(self):
        running = {
            "BackendState": "Running",
            "Self": {"DNSName": "exit-one.example.ts.net."},
        }
        joined = {
            "BackendState": "Running",
            "Self": {"DNSName": "exit-one.example.ts.net."},
        }
        with (
            patch.object(
                session,
                "status",
                side_effect=[
                    running,
                    {"BackendState": "NeedsLogin"},
                    {"BackendState": "NeedsLogin"},
                ]
                + [joined] * 10,
            ),
            patch.object(session.time, "sleep"),
            patch.object(session.subprocess, "run") as run,
        ):
            session.enroll(
                {
                    "hostname": "exit-one",
                    "auth_key_file": "/credential",
                    "flags": ["--accept-dns=false"],
                }
            )
        commands = [call.args[0] for call in run.call_args_list]
        self.assertEqual(commands[0][1], "set")
        self.assertEqual(commands[1][1], "up")
        self.assertIn("--auth-key=file:/credential", commands[1])

    def test_logout_failure_is_visible_after_bounded_retries(self):
        with (
            patch.object(session, "status", return_value={"BackendState": "Running"}),
            patch.object(
                session.subprocess,
                "run",
                side_effect=session.subprocess.TimeoutExpired("logout", 15),
            ) as run,
            patch.object(session.time, "sleep"),
        ):
            with self.assertRaises(session.subprocess.TimeoutExpired):
                session.logout()
        self.assertEqual(run.call_count, 3)

    def test_exit_node_flags_are_rejected_not_deferred(self):
        with self.assertRaisesRegex(ValueError, "egress.exitNode"):
            session.enroll(
                {
                    "hostname": "client",
                    "auth_key_file": "/credential",
                    "flags": ["--accept-dns=false", "--exit-node=vpn-one"],
                }
            )

    def test_running_membership_update_preserves_exit_instead_of_resetting_prefs(self):
        state = {
            "BackendState": "Running",
            "Self": {"DNSName": "client.example.ts.net."},
        }
        with (
            patch.object(session, "status", return_value=state),
            patch.object(session.time, "sleep"),
            patch.object(session.subprocess, "run") as run,
        ):
            session.enroll(
                {
                    "hostname": "client",
                    "flags": ["--accept-dns=false"],
                    "managed_exit": True,
                }
            )
        self.assertEqual(run.call_args.args[0][1], "set")
        self.assertFalse(
            any(flag.startswith("--exit-node=") for flag in run.call_args.args[0])
        )

    def test_suffix_is_not_canonical(self):
        self.assertEqual(
            session.canonical_name(
                {
                    "Self": {
                        "HostName": "exit-one",
                        "DNSName": "exit-one-1.example.ts.net.",
                    }
                }
            ),
            "exit-one-1",
        )

    def test_running_tagged_identity_uses_only_mutable_flags_without_a_new_key(self):
        state = {
            "BackendState": "Running",
            "Self": {
                "DNSName": "client.example.ts.net.",
                "Tags": ["tag:public"],
            },
        }
        with (
            patch.object(session, "status", return_value=state),
            patch.object(session.time, "sleep"),
            patch.object(session.subprocess, "run") as run,
        ):
            session.enroll(
                {
                    "hostname": "client",
                    "flags": ["--advertise-tags=tag:public", "--accept-dns=false"],
                    "managed_exit": True,
                }
            )
        self.assertEqual(
            run.call_args.args[0],
            [
                "tailscale",
                "set",
                "--hostname=client",
                "--accept-dns=false",
                "--exit-node-allow-lan-access=false",
            ],
        )

    def test_running_identity_rejects_missing_different_or_extra_tags(self):
        for tags in ([], ["tag:other"], ["tag:public", "tag:other"]):
            state = {
                "BackendState": "Running",
                "Self": {"DNSName": "client.example.ts.net.", "Tags": tags},
            }
            with (
                self.subTest(tags=tags),
                patch.object(session, "status", return_value=state),
                patch.object(session.subprocess, "run") as run,
            ):
                with self.assertRaisesRegex(ValueError, "tags differ"):
                    session.enroll(
                        {
                            "hostname": "client",
                            "flags": ["--advertise-tags=tag:public"],
                        }
                    )
                run.assert_not_called()

    def test_seed_rejects_shell_fragments(self):
        with patch.object(Path, "read_text", return_value="local-hostname: x; bad\n"):
            with self.assertRaises(ValueError):
                session.instance_hostname({"hostname": "image", "seed": "/seed"})


if __name__ == "__main__":
    unittest.main()
