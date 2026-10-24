"""Exercise the actual evaluated nginx configurations against a local HTTP stub.

Set NIXPKGS_PATH and NGINX_BINARY to enable these rootless integration checks.
No Nix derivations are built and no production services or firewalls are touched.
"""

# pylint: disable=missing-class-docstring,missing-function-docstring

import contextlib
import http.client
import http.server
import json
import os
import socket
import subprocess
import tempfile
import threading
import time
import unittest
from pathlib import Path

from prepare_gateway import read_tokens


class Echo(http.server.BaseHTTPRequestHandler):
    def do_GET(self):  # pylint: disable=invalid-name
        self.respond()

    def do_POST(self):  # pylint: disable=invalid-name
        self.respond()

    def respond(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        payload = json.dumps(
            {"path": self.path, "headers": dict(self.headers), "body": body.decode()}
        ).encode()
        partial = self.headers.get("Range") is not None
        self.send_response(206 if partial else 200)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "public, max-age=2592000")
        self.send_header("Set-Cookie", "session=test; Path=/")
        if partial:
            self.send_header("Content-Range", "bytes 0-9/100")
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, format, *args):  # pylint: disable=redefined-builtin
        pass


def available_port():
    with socket.socket() as connection:
        connection.bind(("127.0.0.1", 0))
        return connection.getsockname()[1]


@unittest.skipUnless(
    os.environ.get("NIXPKGS_PATH") and os.environ.get("NGINX_BINARY"),
    "set NIXPKGS_PATH and NGINX_BINARY for evaluated nginx integration checks",
)
class GatewayIntegrationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Echo)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.addClassCleanup(cls.close_server)
        cls.upstream_port = cls.server.server_port
        cls.gateway_port = available_port()
        cls.backend_port = available_port()
        module = Path(__file__).resolve().parent / "default.nix"
        expression = f"""
          let e = import {os.environ['NIXPKGS_PATH']}/nixos/lib/eval-config.nix {{
            system = builtins.currentSystem;
            modules = [ {module} {{
              boot.isContainer = true;
              system.stateVersion = "26.05";
              services.tailscale.enable = true;
              mine.immich-public-proxy = {{
                enable = true;
                publicUrl = "https://photos.example.com";
                originSecretFile = "/run/test-origin-secret";
                gatewayPort = {cls.gateway_port};
                port = {cls.upstream_port};
                backend = {{
                  enable = true;
                  port = {cls.backend_port};
                  immichPort = {cls.upstream_port};
                }};
              }};
            }} ];
          }}; in {{
            gateway = e.config.system.build.ippGatewayConfig.text;
            backend = e.config.system.build.immichShareBackendConfig.text;
          }}
        """
        result = subprocess.run(
            ["nix-instantiate", "--eval", "--strict", "--json", "--expr", expression],
            capture_output=True,
            text=True,
            check=True,
            timeout=90,
        )
        cls.configurations = json.loads(result.stdout)
        cls.resources = contextlib.ExitStack()
        cls.addClassCleanup(cls.resources.close)
        cls.directory = cls.resources.enter_context(
            tempfile.TemporaryDirectory(prefix="ipp-gateway-test-")
        )
        for role in ("gateway", "backend"):
            directory = Path(cls.directory) / role
            directory.mkdir()
            configuration = cls.configurations[role].replace(
                "/run/ipp-gateway" if role == "gateway" else "/run/immich-share-api",
                str(directory),
            )
            # The production backend binds wildcard addresses behind nftables.
            # The test process must never bind an externally reachable socket.
            configuration = configuration.replace(
                "listen 0.0.0.0:", "listen 127.0.0.1:"
            )
            configuration = configuration.replace(
                f"listen [::]:{cls.backend_port};", ""
            )
            config_file = directory / "nginx.conf"
            config_file.write_text(configuration, encoding="utf-8")
            tokens_file = directory / "tokens"
            tokens_file.write_text("a" * 64 + "\n" + "b" * 64 + "\n", encoding="ascii")
            (directory / "origin-secrets.conf").write_text(
                "".join(f'"{token}" 1;\n' for token in read_tokens(tokens_file)),
                encoding="ascii",
            )
            command = [
                os.environ["NGINX_BINARY"],
                "-e",
                "stderr",
                "-p",
                str(directory) + "/",
                "-c",
                str(config_file),
            ]
            validation = subprocess.run(
                command + ["-t"], check=False, capture_output=True, timeout=10
            )
            if validation.returncode:
                raise AssertionError(validation.stderr.decode())
            process = cls.resources.enter_context(
                subprocess.Popen(
                    command, stdout=subprocess.PIPE, stderr=subprocess.PIPE
                )
            )
            cls.addClassCleanup(cls.stop_nginx, process)
            port = cls.gateway_port if role == "gateway" else cls.backend_port
            for _attempt in range(100):
                if process.poll() is not None:
                    raise RuntimeError("Test nginx exited before becoming ready")
                try:
                    cls.request(port, "/")
                    break
                except OSError:
                    time.sleep(0.02)
            else:
                raise RuntimeError("Test nginx did not become ready")

    @classmethod
    def close_server(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join(timeout=5)

    @staticmethod
    def stop_nginx(process):
        process.terminate()
        stdout, stderr = process.communicate(timeout=5)
        if any(
            value in (stdout + stderr).decode()
            for value in ("a" * 64, "b" * 64, "k" * 67)
        ):
            raise AssertionError("Origin token or share key leaked to gateway logs")

    @staticmethod
    def request(port, path, method="GET", headers=None, body=None):
        connection = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
        try:
            connection.request(method, path, body=body, headers=headers or {})
            response = connection.getresponse()
            return response.status, dict(response.getheaders()), response.read()
        finally:
            connection.close()

    def test_origin_secret_and_rotation(self):
        for token in (None, "wrong", "a" * 64, "b" * 64):
            headers = {} if token is None else {"X-Origin-Verify": token}
            status, response_headers, _body = self.request(
                self.gateway_port, "/share/test", headers=headers
            )
            self.assertEqual(status, 200 if token in ("a" * 64, "b" * 64) else 404)
            self.assertIn("no-store", response_headers["Cache-Control"])

    def test_partial_media_remains_uncached_and_secret_is_not_forwarded(self):
        status, headers, body = self.request(
            self.gateway_port,
            "/share/video/" + "k" * 67 + "/asset",
            headers={
                "X-Origin-Verify": "a" * 64,
                "Range": "bytes=0-9",
                "Authorization": "private",
            },
        )
        self.assertEqual(status, 206)
        self.assertIn("no-store", headers["Cache-Control"])
        self.assertIn("Secure", headers["Set-Cookie"])
        upstream_headers = json.loads(body)["headers"]
        self.assertNotIn("X-Origin-Verify", upstream_headers)
        self.assertNotIn("Authorization", upstream_headers)

    def test_post_methods_are_limited_to_ipp_operations(self):
        headers = {"X-Origin-Verify": "a" * 64}
        for path in ("/share/unlock", "/share/key/download"):
            self.assertEqual(
                self.request(self.gateway_port, path, method="POST", headers=headers)[
                    0
                ],
                200,
            )
        self.assertEqual(
            self.request(
                self.gateway_port, "/api/admin", method="POST", headers=headers
            )[0],
            405,
        )
        self.assertEqual(
            self.request(
                self.gateway_port, "/share/unlock", method="DELETE", headers=headers
            )[0],
            405,
        )

    def test_backend_denies_unscoped_requests_and_privileged_api(self):
        key = "k" * 67
        for path in (
            "/api/admin",
            "/api/users/me",
            "/api/shared-links/me",
            "/api/timeline/bucket",
        ):
            self.assertEqual(self.request(self.backend_port, path)[0], 404)
        self.assertEqual(
            self.request(self.backend_port, "/api/users/me?key=" + key)[0], 404
        )
        self.assertEqual(
            self.request(
                self.backend_port, "/api/shared-links/me?key=" + key, method="POST"
            )[0],
            403,
        )
        self.assertEqual(self.request(self.backend_port, "/api/server/version")[0], 200)

    def test_backend_forwards_only_shared_authentication(self):
        status, _headers, body = self.request(
            self.backend_port,
            "/api/shared-links/me?key=" + "k" * 67,
            headers={
                "Authorization": "private",
                "X-Api-Key": "private",
                "X-HTTP-Method-Override": "DELETE",
                "Cookie": "admin=private; immich_shared_link_token=public-share",
            },
        )
        self.assertEqual(status, 200)
        upstream_headers = json.loads(body)["headers"]
        self.assertNotIn("Authorization", upstream_headers)
        self.assertNotIn("X-Api-Key", upstream_headers)
        self.assertNotIn("X-HTTP-Method-Override", upstream_headers)
        self.assertEqual(
            upstream_headers["Cookie"], "immich_shared_link_token=public-share"
        )


if __name__ == "__main__":
    unittest.main()
