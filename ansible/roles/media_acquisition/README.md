# media_acquisition

Usenet media stack on the media-acquisition LXC: NZBHydra2 (behind a Tor SOCKS
proxy), SABnzbd, Sonarr, Radarr, Bazarr, Jellyseerr (Seerr image) and autoheal as
one Docker Compose project, plus the API configuration of those apps and the cron
jobs that keep the queue moving.

## Hosts

`media_acq_nodes` (ct-srv-media-acq-01), after `common`, `docker` and
`node_exporter_native` in the same play.

```sh
cd ansible && ansible-playbook site.yml --limit media_acq_nodes --tags media_acquisition --check --diff  # dry run first
cd ansible && ansible-playbook site.yml --limit media_acq_nodes --tags media_acquisition
```

The first run needs the apps to have started once: the role reads the Sonarr,
Radarr and SABnzbd API keys from their config files and waits for
`sabnzbd.ini` and Bazarr's `config.yaml` to exist.

## Compose and GitOps converge

`ansible/files/media-acquisition/docker-compose.yml` is a static file with every
image pinned by digest, so Renovate can update it; the role copies it to
`/opt/media-acq/docker-compose.yml` and starts the stack with `pull: missing`.

After that the host keeps itself current
([ADR-054](../../../docs/decisions/ADR-054-media-acq-gitops-converge.md)):
`/usr/local/bin/media-acq-gitops-converge.sh` runs from cron every 5 minutes,
clones `media_acquisition_gitops_repo` over HTTPS into `/opt/media-acq/gitops`,
copies the committed compose file into place and runs `docker compose up -d`.
After 3 consecutive checks in which a container is not `healthy` it rolls back to
the last fully healthy digest set kept in `/opt/media-acq/.gitops-state/good`.
A merged Renovate PR is therefore a deploy for this host.

Published ports: NZBHydra2 5076, SABnzbd 8080, Sonarr 8989, Radarr 7878,
Bazarr 6767, Jellyseerr 5055. `/media` and `/downloads/incomplete` are mounted
into SABnzbd and the *arr apps
([ADR-073](../../../docs/decisions/ADR-073-sab-incomplete-on-hdd-4k-without-remux.md)).

## App configuration applied through the role

- Sonarr: `HD-1080p-DE` quality profile (cloned from profile 1), SABnzbd download
  client, NZBHydra2 indexer, "Block Bonus Disc" release profile.
- Radarr: `4K-HDR-DE` quality profile (WEB/Bluray 2160p and 1080p, no Remux),
  per-quality size caps, import free-space floor, the same download client,
  indexer and release profile.
- Both: custom formats "Block Raw Disc/ISO Releases", "3D-SBS" and "Hindi-Multi"
  with blocking scores in every quality profile.
- SABnzbd: Eweka server block and `tv`/`movies` categories in `sabnzbd.ini`
  (inserted only if absent, with SABnzbd stopped), `fulldisk_autoresume=1`.
- NZBHydra2: SOCKS proxy to the `tor` container on port 9150
  ([ADR-013](../../../docs/decisions/ADR-013-tor-proxy-indexer-queries.md)),
  `proxyIgnoreLocal: true`, batched H2 writes (`databaseWriteDelay`,
  `databaseRetentionTime`).
- Jellyseerr: `settings.json` points at the `sonarr`/`radarr` containers and the
  profiles above, Radarr not marked as a separate 4K server.
- Bazarr: `single_language: false`.

## Scheduled jobs (root crontab)

| Job                            | Schedule     | Log                                     |
| ------------------------------ | ------------ | --------------------------------------- |
| Sonarr `MissingEpisodeSearch`  | 03:00 daily  | none                                    |
| Radarr `MissingMoviesSearch`   | 03:30 daily  | none                                    |
| `media-acq-queue-watchdog.sh`  | every 10 min | `/var/log/media-acq-queue-watchdog.log` |
| `media-acq-missing-search.sh`  | 06:15 daily  | `/var/log/media-acq-missing-search.log` |
| `media-acq-indexer-heal.sh`    | 07:45 daily  | `/var/log/media-acq-indexer-heal.log`   |
| `media-acq-gitops-converge.sh` | every 5 min  | none                                    |

- Queue watchdog: clears Sonarr/Radarr queue items stuck in a warning state for
  longer than `media_acquisition_watchdog_stuck_threshold_min`, notifies Discord
  only when it removes something.
- Missing search: searches monitored but missing titles, skipped when the
  download queue already holds 5 items; the German-audio upgrade search only runs
  with at least `media_acquisition_upgrade_min_free_gb` free on `/media`.
- Indexer heal: re-enables indexers NZBHydra2 disabled after an "unrecoverable
  error", with a strike ledger in `/var/lib/media-acq-heal`.

## Variables

| Variable                                           | Default                           |
| -------------------------------------------------- | --------------------------------- |
| `media_acquisition_base_dir`                       | `/opt/media-acq`                  |
| `media_acquisition_gitops_repo`                    | `dwoitzik/homelab-infrastructure` |
| `media_acquisition_eweka_connections`              | `20`                              |
| `media_acquisition_watchdog_stuck_threshold_min`   | `30`                              |
| `media_acquisition_upgrade_min_free_gb`            | `150`                             |
| `media_acquisition_radarr_max_mb_per_minute`       | `50`                              |
| `media_acquisition_radarr_max_mb_per_minute_2160p` | `220`                             |
| `media_acquisition_radarr_min_free_gb`             | `100`                             |

Vault: `vault_eweka_username`, `vault_eweka_password`,
`vault_media_acquisition_discord_webhook_url`.

## Verify

```sh
docker compose -f /opt/media-acq/docker-compose.yml ps   # all containers healthy
crontab -l | grep media-acq
tail /var/log/media-acq-queue-watchdog.log
```

## State and restore

All app state lives under `/opt/media-acq/<app>/config` on the LXC root disk
(SQLite databases, `sabnzbd.ini`, `nzbhydra.yml`, `settings.json`); the media
library is the host mount at `/media`. The role re-applies the profiles, clients,
indexers and formats above on top of a restored config, but does not create the
apps' databases or the Seerr users and requests. Restore the LXC from its PBS
backup, then run the role.

Related: [ADR-010](../../../docs/decisions/ADR-010-media-acquisition-lxc.md).
