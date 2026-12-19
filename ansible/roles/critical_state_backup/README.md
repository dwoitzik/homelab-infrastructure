# critical_state_backup

Daily, physically separate copy of the small critical state that otherwise sits only
on the Proxmox host and in R2: the Vault raft snapshot and the Postgres dumps.
Velero's pre-backup hooks write both into local-path volumes on `vm-srv-k3s-13`; this
role runs there and copies them to the SSD of `rpi-srv-02`.

## What it sets up

- `/usr/local/sbin/critical-state-backup.sh`: for each entry in
  `critical_state_backup_sources`, finds the local-path directory
  `/var/lib/rancher/k3s/storage/*_<namespace>_<pvc>` and takes the matching non-empty
  files, then sends them with one `rsync -rtL` into a run directory named
  `<UTC time>/<namespace>_<pvc>/` on the target. Only symlinks are staged (in
  `/dev/shm`), nothing is copied to local disk. A missing volume or an empty match
  makes the run exit non-zero, after the rest has been sent.
- `critical-state-backup.service` (oneshot, `Nice=10`, idle I/O class) and
  `critical-state-backup.timer`: daily 06:30 UTC, after Velero's 05:00 UTC
  daily-backup hooks, `Persistent=true`, up to 5 minutes random delay.
- A dedicated key, `/root/.ssh/critical_state_backup_ed25519`, authorized on the target
  for user `critical-state-backup` with
  `command="/usr/bin/rrsync -wo /mnt/ssd/critical-state",restrict` (write-only into that
  directory). The target's ed25519 host key is pinned in `/root/.ssh/known_hosts`.

Default sources:

| Volume                  | Files        |
| ----------------------- | ------------ |
| `vault_vault-snapshots` | `vault.snap` |
| `database_pg-dumps`     | `*.dump`     |
| `apps_pg-dumps`         | `*.dump`     |

Pruning and the freshness metrics run on the receiving side, see
[critical_state_backup_target](../critical_state_backup_target/README.md).

## Key variables

| Variable                                      | Default                        |
| --------------------------------------------- | ------------------------------ |
| `critical_state_backup_storage_dir`           | `/var/lib/rancher/k3s/storage` |
| `critical_state_backup_sources`               | see table above                |
| `critical_state_backup_schedule`              | `*-*-* 06:30:00 UTC`           |
| `critical_state_backup_target_inventory_host` | `rpi-srv-02`                   |
| `critical_state_backup_target_root`           | `/mnt/ssd/critical-state`      |

## Deploy

The target play (`critical_state_backup_target`) comes first in `site.yml`: it creates
the user this role authorizes its key for.

```sh
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags critical_state_backup_target
cd ansible && ansible-playbook site.yml --limit vm-srv-k3s-13 --tags critical_state_backup --check
cd ansible && ansible-playbook site.yml --limit vm-srv-k3s-13 --tags critical_state_backup
```

The authorize task is delegated to `rpi-srv-02`, so that host must be reachable too.
If the `vault-snapshots` or `pg-dumps` PVCs move to another node, the play's host has
to follow them.

## Verify

```sh
systemctl start critical-state-backup.service
journalctl -u critical-state-backup.service -n 5   # "<stamp>: <n> files, <bytes> bytes copied to rpi-srv-02"
```

`CriticalStateCopyStale` (`kubernetes/system/monitoring/silent-failure-alerts.yml`)
fires when any file's newest copy is over 30 hours old, smaller than 4 KiB, or a
volume is missing entirely.

## Restore

`DISASTER-RECOVERY.md`, section "5c. Vault snapshot and Postgres dumps from
rpi-srv-02". The Vault snapshot still needs the old cluster's unseal keys.
