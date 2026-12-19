# postgres_authelia_standby

Physical streaming-replication warm standby of Authelia's CNPG Postgres on `rpi-srv-02`
([ADR-030](../../../docs/decisions/ADR-030-authelia-postgres-warm-standby.md)). It runs
all the time in recovery mode; failover is a promotion. Runs only on `rpi-srv-02`, from
its own playbook.

## What it sets up

- Fails unless the USB SSD is mounted at `postgres_authelia_standby_ssd_mount`
  (`/mnt/ssd`), so the data directory never lands on the SD card.
- PGDG apt repository (signing key pinned by checksum), an unattended-upgrades origin
  for it in `/etc/apt/apt.conf.d/51unattended-upgrades-pgdg`, and
  `postgresql-<version>` plus `postgresql-client-<version>`. Debian's default `main`
  cluster is dropped.
- `/var/lib/postgresql/.pgpass` with the replication password.
- Seeding, only when the data directory has no `PG_VERSION` yet: `pg_basebackup -X stream`
  from the primary over TLS into
  `/mnt/ssd/postgres-authelia-standby/<version>/main`, creating the replication slot if
  it does not exist, then `standby.signal`. A later run never writes `standby.signal`
  again, so it cannot pull a promoted instance back into recovery.
- `override.conf` in PGDATA (replaces the copy from CNPG): `primary_conninfo`,
  `primary_slot_name`, no restore or archive command, local logging and socket paths.
- `pg_hba.conf` in PGDATA: local `postgres` peer, and `authelia` from the k3s node
  addresses only (`postgres_authelia_standby_client_ips`), used after a promotion.
- `postgres-authelia-standby.service`: a standalone unit running `postgres -D <PGDATA>`
  as `postgres`, with `RequiresMountsFor` on the SSD. Enabled and started.

## Variables

| Variable                                     | Default              | Purpose                                                     |
| -------------------------------------------- | -------------------- | ----------------------------------------------------------- |
| `postgres_authelia_standby_pg_version`       | `"19"`               | Server major; must match the primary. Selects the data dir. |
| `postgres_authelia_standby_primary_host`     | `10.0.20.203`        | The replication LoadBalancer Service of the primary.        |
| `postgres_authelia_standby_replication_user` | `rpi02_replica`      | Replication role on the primary.                            |
| `postgres_authelia_standby_replication_slot` | `rpi02_standby_slot` | Physical slot on the primary.                               |
| `postgres_authelia_standby_client_ips`       | k3s node addresses   | Allowed `authelia` clients in `pg_hba.conf`.                |

## Deploy

```sh
cd ansible && ansible-playbook postgres-authelia-standby.yml --check --diff
cd ansible && ansible-playbook postgres-authelia-standby.yml
```

## Verify, fail over, reseed

All in [failover-authelia-postgres.md](../../../docs/runbooks/failover-authelia-postgres.md):
section 0 checks that the standby streams, the numbered steps promote it, "Reseed the
standby" rebuilds it (stop the unit, remove the data directory, drop the slot, rerun the
playbook), and "After a major upgrade of the primary" covers bumping
`postgres_authelia_standby_pg_version`.

`AutheliaPostgresStandbyNotStreaming` (`kubernetes/system/monitoring/postgres-alerts.yml`)
fires when the slot is inactive, far behind or gone.

## Dependencies

- `vault_postgres_authelia_rpi02_replica_password` (Ansible Vault).
- The SSD mount from `rpi_optimize` (`host_vars/rpi-srv-02.yml`), and its host firewall
  rule that admits port 5432 from the k3s nodes.
- On the cluster side: the replication user, the slot limit and the replication Service
  in `kubernetes/system/postgres/`.
