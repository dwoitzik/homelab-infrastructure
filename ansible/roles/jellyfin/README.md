# jellyfin

Jellyfin as a Docker Compose stack on its own LXC, with VAAPI hardware transcode
through the LXC's `/dev/dri/renderD128` passthrough
([ADR-031](../../../docs/decisions/ADR-031-jellyfin-stays-lxc-not-k8s.md)).

## Hosts

`jellyfin_nodes` (ct-srv-jellyfin-01), after `common`, `docker` and
`node_exporter_native` in the same play.

```sh
cd ansible && ansible-playbook site.yml --limit jellyfin_nodes --tags jellyfin --check --diff  # dry run first
cd ansible && ansible-playbook site.yml --limit jellyfin_nodes --tags jellyfin
```

## What it deploys

`<jellyfin_base_dir>/docker-compose.yml` (from `templates/docker-compose.yml.j2`)
and brings the stack up:

- Image `jellyfin/jellyfin`, pinned by tag and digest, container `jellyfin`,
  port 8096.
- Device `/dev/dri/renderD128`, extra group `992` (the render group inside the
  LXC, matching `device_passthrough` in `terraform/stacks/proxmox/lxc.tf`).
- Mounts: `<jellyfin_base_dir>/config` to `/config`, `/jellyfin-cache` to `/cache`,
  `/media` to `/media` read-write (in-app deletion needs write access).
- `XDG_CACHE_HOME=/config/xdg-cache`, so Mesa's shader caches stay out of
  `/cache`.

The LXC, its mount points and the GPU passthrough come from Terraform
(`terraform/stacks/proxmox/lxc.tf`), not from this role.

## Variables

| Variable                 | Default                     |
| ------------------------ | --------------------------- |
| `jellyfin_base_dir`      | `/opt/jellyfin`             |
| `jellyfin_tz`            | `Europe/Berlin`             |
| `jellyfin_published_url` | `https://media.woitzik.dev` |

`jellyfin_puid` and `jellyfin_pgid` are defined but not used by the template.

## Verify

```sh
docker ps --filter name=jellyfin
curl -s http://localhost:8096/health
```

Hardware transcode shows up in the Jellyfin dashboard under active streams; HDR
tone-mapping is not hardware-accelerated on this host
([ADR-068](../../../docs/decisions/ADR-068-4k-hdr-transcode-not-hardware-accelerated.md)).

## State and restore

Libraries, users and watch history live in `<jellyfin_base_dir>/config` on the LXC
root disk; the media itself is the host mount at `/media`. Restore the LXC from
its PBS backup (`DISASTER-RECOVERY.md`), then run the role.

Public exposure: [ADR-064](../../../docs/decisions/ADR-064-jellyfin-public-exposure.md).
