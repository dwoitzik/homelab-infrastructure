# Nextcloud

Files/CalDAV/CardDAV — deployed, but **confirmed never actually put into use**
(operator-confirmed directly during the 2026-08-13 recovery, after an exhaustive check
across every plausible data location turned up nothing). Not a data-loss situation.

## Storage

`nfs-client` PVCs: `nextcloud-data` (files) and `nextcloud-db-data-pg18` (Postgres,
own StatefulSet, not CNPG). A prior PG14→16→18 migration history exists in the
manifest's own comments — old PVCs are kept declared-but-unused as a rollback path
rather than deleted immediately after each migration.

## Postgres major upgrades

Nextcloud's and Paperless's databases are plain `postgres` images, not CNPG, and stay on
the newest major their app supports upstream (Nextcloud 35: up to 18; Paperless's
reference compose ships 18). Renovate holds these majors on the Dependency Dashboard
until approved, because a plain image bump is not an upgrade: with the volume at
`/var/lib/postgresql`, the new image initialises an empty `/var/lib/postgresql/<major>/docker`
next to the old directory and the app comes up on an empty database.

Procedure (dump and restore, old directory kept as the rollback):

1. Turn off auto-sync on the ArgoCD Application, scale the app (and its CronJob) to 0.
2. `pg_dump -Fc` from the old server, copy it off the cluster, check it with
   `pg_restore --list`, note per-table row counts.
3. Merge the image bump and apply only the Postgres StatefulSet; the new major starts
   with an empty database and the role from `POSTGRES_USER`.
4. `pg_restore --no-owner --role=<user> -d <db>` the dump, compare row counts, `ANALYZE`.
5. Re-enable auto-sync, check the app. Rollback before step 5: old image, old directory.
   Remove `/var/lib/postgresql/<old major>` once the new one has run for a week.

## Known gotchas

- **First-ever boot is slow** (runs Nextcloud's own install/migration sequence before
  Apache serves anything) — under heavy simultaneous cluster load this can exceed a
  tightly-set liveness probe's grace window, causing a crash-loop that never actually
  finishes installing (each restart kills it mid-install, the next attempt starts over).
  `readinessProbe`/`livenessProbe` `failureThreshold` should stay generous for this
  reason even though steady-state restarts (already installed) come up fast regardless.
- If a crash-loop leaves a stale `nextcloud-init-sync.lock` file in `/var/www/html`,
  every subsequent boot waits on it indefinitely ("Another process is initializing
  Nextcloud") even though nothing is actually still running — remove it manually
  (`rm /var/www/html/nextcloud-init-sync.lock`) if this happens.
- Postgres 18's image needs a single mount at `/var/lib/postgresql` (not the old
  16-style `/var/lib/postgresql/data` + subPath) — see the manifest's own comment,
  `docker-library/postgres#1259`.
- Redis here runs with persistence explicitly disabled
  (`redis-server --save "" --appendonly no`) — a prior real incident had it silently
  refusing all writes (including PHP session writes) after repeatedly failing to write
  RDB snapshots to the read-only root filesystem, which looked like an unrelated
  capabilities/auth problem at first.
