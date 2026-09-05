#!/usr/bin/env fish

set -l failed 0

function run_file_style_checks
    if not type -q python3
        echo "  python3 not found, skipping file style checks"
        return 0
    end

    echo "Running JSON syntax check..."
    echo "Running YAML syntax check..."
    echo "Running trailing whitespace check..."
    echo "Running final newline check..."
    echo "Running line endings check..."
    echo "Running byte-order mark check..."
    python3 -c '
import json
import subprocess
import sys
from pathlib import Path

try:
    import yaml
except Exception:
    yaml = None

result = subprocess.run(
    ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"],
    check=True,
    stdout=subprocess.PIPE,
)
files = [Path(p) for p in result.stdout.decode("utf-8", "surrogateescape").split("\0") if p]
files = [path for path in files if path.exists() or path.is_symlink()]
errors = []
byte_style_excluded_suffixes = {".diff", ".patch", ".svg"}

for path in files:
    if path.is_symlink():
        continue
    suffix = path.suffix.lower()
    if suffix in byte_style_excluded_suffixes:
        continue
    try:
        data = path.read_bytes()
    except OSError as exc:
        errors.append(f"{path}: can not read file: {exc}")
        continue
    if b"\0" in data:
        continue
    if data.startswith((b"\xef\xbb\xbf", b"\xff\xfe", b"\xfe\xff")):
        errors.append(f"{path}: byte-order mark is not allowed")
    if data and not data.endswith(b"\n"):
        errors.append(f"{path}: missing final newline")
    if b"\r\n" in data or b"\r" in data:
        errors.append(f"{path}: CRLF/CR line endings are not allowed")
    for line_no, line in enumerate(data.splitlines(), 1):
        if line.endswith((b" ", b"\t")):
            if suffix == ".md" and line.endswith(b"  ") and not line.endswith(b"\t"):
                continue
            errors.append(f"{path}:{line_no}: trailing whitespace")
            break

for path in files:
    if path.is_symlink():
        continue
    suffix = path.suffix.lower()
    if suffix == ".json":
        try:
            json.loads(path.read_text(encoding="utf-8"))
        except Exception as exc:
            errors.append(f"{path}: invalid JSON: {exc}")
    elif suffix in {".yaml", ".yml"}:
        if yaml is None:
            continue
        try:
            list(yaml.safe_load_all(path.read_text(encoding="utf-8")))
        except Exception as exc:
            errors.append(f"{path}: invalid YAML: {exc}")

if yaml is None:
    print("  PyYAML not found, skipping YAML syntax checks", file=sys.stderr)

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
'
end

# Format Nix files
set nix_files (git ls-files --cached --others --exclude-standard '*.nix')
set existing_nix_files
for file in $nix_files
    if test -e $file
        set -a existing_nix_files $file
    end
end
set nix_files $existing_nix_files
if test (count $nix_files) -gt 0
    nixpkgs-fmt $nix_files
    or set failed 1
end

# Run pre-commit on all files (if available)
if type -q pre-commit
    set -l skipped_hooks check-merge-conflicts
    if set -q SKIP; and test -n "$SKIP"
        set skipped_hooks "$SKIP,check-merge-conflicts"
    end
    env SKIP=$skipped_hooks pre-commit run --all-files
    or set failed 1
else
    echo "pre-commit not found, running linters manually..."

    # Nix linters - skip hardware-configuration.nix files as configured in pre-commit
    if type -q statix
        echo "Running statix..."
        statix check . -i \
            '*hardware-configuration.nix'
        or set failed 1
    else
        echo "  statix not found, skipping"
    end

    if type -q deadnix
        echo "Running deadnix..."
        set deadnix_files (string match -v '*hardware-configuration.nix' $nix_files)
        if test (count $deadnix_files) -gt 0
            deadnix --fail $deadnix_files
            or set failed 1
        end
    else
        echo "  deadnix not found, skipping"
    end

    # JavaScript/TypeScript linters
    if type -q prettier
        echo "Running prettier..."
        prettier --check .
        or set failed 1
    else
        echo "  prettier not found, skipping"
    end

    if type -q eslint
        echo "Running eslint..."
        eslint .
        or set failed 1
    else
        echo "  eslint not found, skipping"
    end

    # Python linters
    if type -q black
        echo "Running black..."
        black --check .
        or set failed 1
    else
        echo "  black not found, skipping"
    end

    if type -q isort
        echo "Running isort..."
        isort --check-only .
        or set failed 1
    else
        echo "  isort not found, skipping"
    end

    if type -q pylint
        echo "Running pylint..."
        set py_files (git ls-files --cached --others --exclude-standard '*.py')
        if test (count $py_files) -gt 0
            pylint $py_files
            or set failed 1
        end
    else
        echo "  pylint not found, skipping"
    end

    echo "Manual linting complete!"
end

run_file_style_checks
or set failed 1

exit $failed
