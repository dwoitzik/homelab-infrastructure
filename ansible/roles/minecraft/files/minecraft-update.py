#!/usr/bin/env python3
"""Update the Paper server and its plugins together, with rollback.

Versions are pinned in <dir>/.env, so a plain container restart never changes them.
The Minecraft version only moves up, and only once every plugin has a release for it.
"""
import datetime
import fcntl
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.parse
import urllib.request

BASE = sys.argv[1]
CONTAINER = sys.argv[2]
DATA = sys.argv[3]
ENV = f"{BASE}/.env"
FAILED = f"{BASE}/.update-failed.json"
BACKUP = f"{BASE}/pre-update-backup"
LOADERS = {"paper", "spigot", "bukkit", "purpur"}
BAD_LOG = re.compile(
    r"Could not load|Error occurred while enabling|Failed to (load|enable)|Disabling .* due to", re.I
)


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "minecraft-update-script"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def run(*cmd, check=True):
    return subprocess.run(cmd, check=check, capture_output=True, text=True, cwd=BASE).stdout


def key(version):
    return tuple(int(p) for p in version.split("."))


def read_env():
    if not os.path.exists(ENV):
        return {}
    with open(ENV) as f:
        return dict(line.rstrip("\n").split("=", 1) for line in f if "=" in line)


def write_env(values):
    with open(ENV + ".tmp", "w") as f:
        f.writelines(f"{k}={v}\n" for k, v in values.items())
    os.replace(ENV + ".tmp", ENV)


def paper_build(version):
    """Newest stable build, or None while Paper only has test builds."""
    builds = get(f"https://fill.papermc.io/v3/projects/paper/versions/{version}/builds")
    stable = [b["id"] for b in builds if b["channel"] in ("STABLE", "RECOMMENDED")]
    return max(stable, default=None)


def wanted(current, plugins):
    releases = {}
    for slug in plugins:
        versions = get(f"https://api.modrinth.com/v2/project/{urllib.parse.quote(slug)}/version")
        releases[slug] = [
            v for v in versions if v["version_type"] == "release" and LOADERS & set(v["loaders"])
        ]
    groups = get("https://fill.papermc.io/v3/projects/paper")["versions"].values()
    candidates = [v for g in groups for v in g if re.fullmatch(r"[\d.]+", v) and key(v) >= key(current)]
    for mc in sorted(candidates, key=key, reverse=True):
        pick = {}
        for slug, versions in releases.items():
            fit = [v for v in versions if mc in v["game_versions"]]
            if not fit:
                print(f"{mc}: no release of {slug}")
                break
            pick[slug] = max(fit, key=lambda v: v["date_published"])["id"]
        else:
            build = paper_build(mc)
            if build:
                return {
                    "MC_VERSION": mc,
                    "PAPER_BUILD": str(build),
                    "MODRINTH_PROJECTS": ",".join(f"{s}:{i}" for s, i in pick.items()),
                }
            print(f"{mc}: no stable Paper build")
    sys.exit(f"no Minecraft version >= {current} is supported by every plugin")


def running():
    out = run("docker", "inspect", "-f", "{{.State.Running}}", CONTAINER, check=False)
    return out.strip() == "true"


def players():
    # EssentialsX replaces /list with its own wording.
    out = run("docker", "exec", CONTAINER, "rcon-cli", "minecraft:list")
    match = re.search(r"There are (\d+) of", out)
    if not match:
        sys.exit("cannot read the player count")
    return int(match[1])


def start():
    """Start the server; return None when it is healthy with every plugin enabled."""
    since = datetime.datetime.now(datetime.timezone.utc).isoformat()
    try:
        run("docker", "compose", "up", "-d", "--force-recreate")
    except subprocess.CalledProcessError as e:
        return e.stderr[-300:]
    for _ in range(80):
        time.sleep(6)
        status = run("docker", "inspect", "-f", "{{.State.Health.Status}} {{.RestartCount}}", CONTAINER)
        health, restarts = status.split()
        if int(restarts) > 0:
            return "container restarts in a loop"
        if health == "healthy":
            break
    else:
        return "not healthy after 8 minutes"
    proc = subprocess.run(
        ["docker", "logs", "--since", since, CONTAINER], capture_output=True, text=True, check=True
    )
    bad = [line for line in (proc.stdout + proc.stderr).splitlines() if BAD_LOG.search(line)]
    return bad[0] if bad else None


def patch_targets():
    names = sorted(os.listdir(f"{BASE}/patches"))
    files = [json.load(open(f"{BASE}/patches/{n}"))["file"] for n in names]
    return [f.replace("/data", DATA, 1) for f in files]


def main():
    lock = open(f"{BASE}/.update.lock", "w")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    with open(f"{BASE}/plugins.txt") as f:
        plugins = f.read().split()
    old = read_env()
    current = old.get("MC_VERSION")
    if not current:
        with open(f"{DATA}/.papermc-manifest.json") as f:
            current = json.load(f)["minecraftVersion"]
    new = wanted(current, plugins)
    if new == old:
        print("up to date")
        return
    if os.path.exists(FAILED) and json.load(open(FAILED)) == new:
        print("skipping a set of versions that already failed")
        return
    if running():
        if players():
            print("players online, trying again later")
            return
        run("docker", "exec", CONTAINER, "rcon-cli", "save-all flush")
        run("docker", "stop", "-t", "90", CONTAINER)

    shutil.rmtree(BACKUP, ignore_errors=True)
    try:
        run("cp", "-a", DATA, BACKUP)
    except subprocess.CalledProcessError as e:
        run("docker", "start", CONTAINER, check=False)
        sys.exit(f"backup failed, nothing changed: {e.stderr[-300:]}")
    fresh_config = not all(os.path.exists(p) for p in patch_targets())
    write_env(new)
    error = start()
    # Patches only apply to files that exist, and plugins write theirs on the first start.
    if not error and fresh_config:
        error = start()
    if not error:
        print("updated to", json.dumps(new))
        if os.path.exists(FAILED):
            os.remove(FAILED)
        return

    print("update failed:", error)
    print(run("docker", "logs", "--tail", "40", CONTAINER, check=False))
    with open(FAILED, "w") as f:
        json.dump(new, f)
    run("docker", "rm", "-f", CONTAINER, check=False)
    shutil.rmtree(DATA)
    run("cp", "-a", BACKUP, DATA)
    if not old:
        sys.exit("first run failed: data restored, server left stopped")
    write_env(old)
    again = start()
    sys.exit(f"rolled back to {old['MC_VERSION']}" + (f", which also fails: {again}" if again else ""))


main()
