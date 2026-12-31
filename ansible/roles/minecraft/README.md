# minecraft

Paper survival server with plugins, as a Docker Compose stack on the DMZ games LXC. The
server and its plugins update themselves.

## Hosts

`dmz_games` (ct-dmz-games-01). `common`, `docker` and `monitoring_agent` reach this
host through the `nodes` play.

```sh
cd ansible && ansible-playbook site.yml --limit dmz_games --tags minecraft --check --diff  # dry run first
cd ansible && ansible-playbook site.yml --limit dmz_games --tags minecraft
```

## What it deploys

- `/opt/minecraft/docker-compose.yml` with one service, `minecraft-4` (container
  `mc-server-4`): image `itzg/minecraft-server` pinned by digest, `TYPE=PAPER`,
  `INIT_MEMORY=2G`, `MAX_MEMORY=4G`, port 25565. A digest bump needs a role run.
- World data in `/opt/minecraft/data-4`, mounted at `/data`.
- The plugins in `minecraft_plugins` (`defaults/main.yml`), downloaded from Modrinth.
- `files/patches/*.json`: the plugin settings that differ from the defaults, applied to
  the plugins' own config files at every start. Change settings here, not in the file.
- The MOTD (`minecraft_motd_line1`, `minecraft_motd_line2`), with the whitelisted players' names read from the host.
- `minecraft-update.timer` and `/usr/local/sbin/minecraft-update.py`.

## Updates

Between 04:40 and 07:40, when nobody is online, `minecraft-update.py`:

1. Looks up the newest Minecraft version that has a stable Paper build and a release of
   every plugin. It never goes below the current version, because a world cannot be
   downgraded. ViaVersion lets players with a newer client join in the meantime.
2. If anything is new, stops the server and copies the data directory to
   `/opt/minecraft/pre-update-backup` (one generation).
3. Pins the new versions in `/opt/minecraft/.env` and starts the server.
4. If the server does not become healthy or a plugin fails to load, restores the copy and
   the old versions, and fails the unit, which raises `SystemdUnitFailed`. The same set of
   versions is not tried again (`.update-failed.json`).

Run it by hand with `systemctl start minecraft-update`. To add a plugin, append its
Modrinth slug to `minecraft_plugins` and run the role. A plugin that stops getting
releases holds back the Minecraft version; the journal names it.

## Slow connections

At join the server queues several MB of chunks, and its keepalive waits behind them. With
Paper's default limit of 30 s a player on a slow line is kicked with "keepalive timeout".
`minecraft_keepalive_seconds` is therefore 120. In a test with throttled clients, 0.3 Mbit/s was
kicked at 30 s, and both 0.3 and 0.15 Mbit/s stayed connected at 120 s. A lower chunk send rate
alone did not help. The cost: a player whose line is dead stays in the world for up to 2 minutes.

## Access

LAN players reach the server through the NPM stream proxy on the DMZ proxy host
(`npm_stream_ports` in `group_vars/dmz_proxies.yml`, role `nginx_proxy_manager`);
the firewall rules and DNS for that path are in
[ADR-055](../../../docs/decisions/ADR-055-lan-minecraft-dmz-access.md).

## Verify

```sh
docker ps --filter name=mc-server-4
docker exec mc-server-4 rcon-cli plugins     # all green
journalctl -u minecraft-update -n 20
cat /opt/minecraft/.env                      # pinned versions
```

## State

The world lives in `/opt/minecraft/data-4` on the LXC root disk, and the nightly PBS job
backs up the whole container. Restore the LXC from PBS (`DISASTER-RECOVERY.md`), then run
the role. For griefing or accidents, operators can use CoreProtect in the game
(`/co inspect`, `/co rollback`).
