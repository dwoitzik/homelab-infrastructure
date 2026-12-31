# playit

The playit.gg agent on the DMZ games LXC. It carries remote players to the Minecraft server
without a WAN port-forward (ADR-033).

## Hosts

`dmz_games` (ct-dmz-games-01).

```sh
cd ansible && ansible-playbook site.yml --limit dmz_games --tags playit --check --diff
cd ansible && ansible-playbook site.yml --limit dmz_games --tags playit
```

## What it deploys

- The playit apt repository with its key, and the `playit` package.
- `playit-update.timer` (04:10 to 07:10) and `/usr/local/sbin/playit-update.sh`. An update
  drops everyone on the tunnel, so it only runs while nobody is online. If the new version does
  not connect, the script installs the old one again, never retries that version and fails the
  unit, which raises `SystemdUnitFailed`.

## Not managed here

`/etc/playit/playit.toml` holds the agent secret. It exists only on the host and in its PBS
backup. On a new host without that backup, run `playit` once and claim the agent in the
playit.gg dashboard. Tunnels are created in the dashboard too.

## Verify

```sh
systemctl status playit playit-update.timer
journalctl -u playit-update -n 20
tail /var/log/playit/playit.log              # "playit connected; tunnels loaded"
```

A player who drops after 30 to 120 seconds with "keepalive timeout" has a slow or stalled line.
See "Slow connections" in the [minecraft role](../minecraft/README.md).
