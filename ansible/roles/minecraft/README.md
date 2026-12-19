# minecraft

Paper Minecraft server as a Docker Compose stack on the DMZ games LXC.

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
  `VERSION=LATEST`, `INIT_MEMORY=2G`, `MAX_MEMORY=4G`, port 25565.
- World data in `/opt/minecraft/data-4`, mounted at `/data`.
- The stack is started with `remove_orphans: true`, so a service removed from the
  compose file is also removed from the host.

The compose file is inline in `tasks/main.yml`; the role has no variables.

## Access

LAN players reach the server through the NPM stream proxy on the DMZ proxy host
(`npm_stream_ports` in `group_vars/dmz_proxies.yml`, role `nginx_proxy_manager`);
the firewall rules and DNS for that path are in
[ADR-055](../../../docs/decisions/ADR-055-lan-minecraft-dmz-access.md).

## Verify

```sh
docker ps --filter name=mc-server-4
docker logs --tail 20 mc-server-4
```

## State

The world lives in `/opt/minecraft/data-4` on the LXC root disk; this role does not
back it up. Restore the LXC from PBS (`DISASTER-RECOVERY.md`), then run the role.
