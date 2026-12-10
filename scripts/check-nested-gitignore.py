#!/usr/bin/env python3
"""Fails when a nested .gitignore spells a pattern from the repository root.

Patterns in a nested .gitignore are relative to its own directory, so
`kubernetes/apps/authelia/users_database.yml` inside
`kubernetes/apps/authelia/.gitignore` matches nothing and the file it was
meant to hide gets committed.
"""
import subprocess
import sys


def main() -> int:
    files = subprocess.run(
        ["git", "ls-files", "*.gitignore", "**/.gitignore"],
        capture_output=True, text=True, check=True,
    ).stdout.split()
    bad = []
    for path in sorted(set(files)):
        directory = path.rsplit("/", 1)[0] if "/" in path else ""
        if not directory:
            continue
        with open(path) as f:
            for number, line in enumerate(f, 1):
                pattern = line.strip().lstrip("!").lstrip("/")
                if pattern.startswith(directory + "/"):
                    bad.append(f"{path}:{number}: '{line.strip()}' is relative to "
                               f"the repo root; write '/{pattern[len(directory) + 1:]}'")
    for entry in bad:
        print(entry)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
