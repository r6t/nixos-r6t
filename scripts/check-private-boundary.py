#!/usr/bin/env python3
"""Check a source tree for configured private-boundary leak patterns."""

# pylint: disable=invalid-name

import argparse
import re
import subprocess
import sys
from pathlib import Path


def iter_files(root: Path):
    """Yield files under root, preferring Git-tracked files in repositories."""
    git_dir = root / ".git"
    if git_dir.exists():
        result = subprocess.run(
            ["git", "-C", str(root), "ls-files", "-z"],
            check=False,
            stderr=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
        )
        if result.returncode == 0:
            for name in result.stdout.decode("utf-8", "surrogateescape").split("\0"):
                if name:
                    yield root / name
            return

    ignored_dirs = {".direnv", ".git"}
    for path in root.rglob("*"):
        if path.is_file() and ignored_dirs.isdisjoint(path.parts):
            yield path


def load_patterns(path: Path):
    """Load literal and regex patterns from a boundary-pattern file."""
    patterns = []
    for line_no, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        kind = "literal"
        value = line
        if ":" in line:
            prefix, rest = line.split(":", 1)
            if prefix in {"literal", "regex"}:
                kind = prefix
                value = rest
        if not value:
            continue
        if kind == "literal":
            patterns.append((line_no, line, re.compile(re.escape(value))))
        else:
            patterns.append((line_no, line, re.compile(value)))
    return patterns


def is_text(path: Path):
    """Return UTF-8 text content for path, or None for binary/unreadable files."""
    try:
        data = path.read_bytes()
    except OSError:
        return None
    if b"\0" in data:
        return None
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return None


def main():
    """Run the private-boundary check command."""
    parser = argparse.ArgumentParser(
        description="Check a tree for private-boundary leak patterns."
    )
    parser.add_argument("--root", required=True, type=Path)
    parser.add_argument("--patterns", required=True, type=Path)
    args = parser.parse_args()

    patterns = load_patterns(args.patterns)
    if not patterns:
        print(
            f"{args.patterns}: no private-boundary patterns configured", file=sys.stderr
        )
        return 1

    findings = []
    for path in iter_files(args.root):
        if path.is_symlink():
            continue
        text = is_text(path)
        if text is None:
            continue
        display = (
            path.relative_to(args.root) if path.is_relative_to(args.root) else path
        )
        for line_no, line in enumerate(text.splitlines(), 1):
            for pattern_no, pattern_text, pattern in patterns:
                if pattern.search(line):
                    findings.append(
                        f"{display}:{line_no}: matched pattern {pattern_no} ({pattern_text})"
                    )

    if findings:
        print("Private-boundary check failed:", file=sys.stderr)
        print("\n".join(findings), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
