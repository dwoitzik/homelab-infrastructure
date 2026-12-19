#!/usr/bin/env python3
"""Fail when an argon2 hash in the Authelia config has no GitGuardian ignore.

GitGuardian's generic high-entropy detector reports every Authelia OIDC client
hash as a leaked secret. They are one-way digests, so each one gets an
exact-match entry in .gitguardian.yaml; this check keeps that list complete,
in the same commit that adds or rotates a hash.
"""
import re
import sys
from pathlib import Path

import yaml

CONFIG = Path("kubernetes/apps/authelia/configmap.yml")
GG = Path(".gitguardian.yaml")
HASH = re.compile(r"\$argon2id\$[A-Za-z0-9=,$+/]+")


def main() -> int:
    hashes = {h.rstrip("'\"") for h in HASH.findall(CONFIG.read_text())}
    gg = yaml.safe_load(GG.read_text()) or {}
    ignored = {m.get("match") for m in gg.get("secret", {}).get("ignored_matches", [])}
    missing = sorted(hashes - ignored)
    stale = sorted(
        m for m in ignored if isinstance(m, str) and m.startswith("$argon2id$") and m not in hashes
    )
    for h in missing:
        print(f"{CONFIG}: argon2 hash {h[:40]}... has no ignored_matches entry in {GG}")
    for h in stale:
        print(f"{GG}: ignored hash {h[:40]}... is no longer in {CONFIG}; remove it")
    return 1 if missing or stale else 0


if __name__ == "__main__":
    sys.exit(main())
