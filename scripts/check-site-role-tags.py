#!/usr/bin/env python3
"""Fails when a role in ansible/site.yml has no tag named after it.

Runbooks apply single roles with `--tags <role>`. A bare role entry matches no
tag, so that command runs nothing and still reports ok.
"""
import sys

import yaml

PATH = "ansible/site.yml"


def main() -> int:
    with open(PATH) as f:
        plays = yaml.safe_load(f) or []
    bad = []
    for play in plays:
        for entry in play.get("roles") or []:
            if isinstance(entry, str):
                bad.append(f"{play.get('name')}: {entry} (no tags)")
                continue
            name = entry.get("role") or entry.get("name")
            tags = entry.get("tags") or []
            tags = [tags] if isinstance(tags, str) else tags
            if name not in tags:
                bad.append(f"{play.get('name')}: {name} (tags {tags})")
    for line in bad:
        print(f"{PATH}: role without its own tag: {line}")
    if bad:
        print("Write roles as `- role: <name>` with `tags: [<name>]`.")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
