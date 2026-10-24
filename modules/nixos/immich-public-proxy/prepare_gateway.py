"""Validate runtime credentials and produce an nginx map without store secrets."""

import os
import re
from pathlib import Path


def read_tokens(path):
    """Allow two tokens during rolling rotation, rejecting nginx syntax injection."""
    text = Path(path).read_text(encoding="ascii")
    tokens = text.splitlines()
    if len(tokens) not in (1, 2) or any(
        re.fullmatch("[a-f0-9]{64}", token) is None for token in tokens
    ):
        raise ValueError("Expected one or two 64-character lowercase hex origin tokens")
    if len(set(tokens)) != len(tokens):
        raise ValueError("Origin tokens must be distinct")
    return tokens


def main():
    """Credentials are readable only by this service, including during rotation."""
    tokens = read_tokens(Path(os.environ["CREDENTIALS_DIRECTORY"]) / "origin-secrets")
    destination = Path(os.environ["RUNTIME_DIRECTORY"]) / "origin-secrets.conf"
    descriptor = os.open(
        destination, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600
    )
    with os.fdopen(descriptor, "w", encoding="ascii") as output:
        output.writelines(f'"{token}" 1;\n' for token in tokens)


if __name__ == "__main__":
    main()
