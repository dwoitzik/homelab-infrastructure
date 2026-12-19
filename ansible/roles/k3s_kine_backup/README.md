# k3s_kine_backup

Off-host copies of the k3s datastore (kine/SQLite, ADR-015). PBS backs up the whole
k3s server VM, but to the same physical host; these copies land on the SSD of
`rpi-srv-02`. Runs on `vm-srv-k3s-11`, the node that holds
`/var/lib/rancher/k3s/server/db/state.db`.

## What it sets up

- `/usr/local/sbin/k3s-kine-backup.sh`: `VACUUM INTO` a copy of `state.db` (one
  consistent point in time while k3s writes), `PRAGMA integrity_check` on the copy,
  `zstd -10`, then `rsync` to the target as `state-<UTC time>.db.zst`. The copy is
  staged in `/dev/shm`, so a run adds no writes to the host NVMe.
- `k3s-kine-backup.service` (oneshot, `Nice=10`, idle I/O class) and
  `k3s-kine-backup.timer`: every 6 hours at minute 20, `Persistent=true`, up to
  5 minutes random delay.
- A dedicated key, `/root/.ssh/kine_backup_ed25519`. The role authorizes it on the
  target for user `kine-backup` with `command="/usr/bin/rrsync -wo /mnt/ssd/k3s-kine",restrict`:
  the key can only write into that directory, never read copies back. The target's
  ed25519 host key is pinned in `/root/.ssh/known_hosts`.

Pruning and the freshness metrics run on the receiving side, see
[k3s_kine_backup_target](../k3s_kine_backup_target/README.md).

## Key variables

| Variable                                | Default                                   |
| --------------------------------------- | ----------------------------------------- |
| `k3s_kine_backup_db`                    | `/var/lib/rancher/k3s/server/db/state.db` |
| `k3s_kine_backup_staging_dir`           | `/dev/shm`                                |
| `k3s_kine_backup_schedule`              | `*-*-* 00/6:20:00`                        |
| `k3s_kine_backup_target_inventory_host` | `rpi-srv-02`                              |
| `k3s_kine_backup_target_root`           | `/mnt/ssd/k3s-kine`                       |

## Deploy

The target play (`k3s_kine_backup_target`) comes first in `site.yml`: it creates the
user this role authorizes its key for.

```sh
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags k3s_kine_backup_target
cd ansible && ansible-playbook site.yml --limit vm-srv-k3s-11 --tags k3s_kine_backup --check
cd ansible && ansible-playbook site.yml --limit vm-srv-k3s-11 --tags k3s_kine_backup
```

The authorize task is delegated to `rpi-srv-02`, so that host must be reachable too.

## Verify

```sh
systemctl start k3s-kine-backup.service
journalctl -u k3s-kine-backup.service -n 5   # "state-<time>.db.zst (<n> kine rows, <bytes> bytes) copied to rpi-srv-02"
systemctl list-timers k3s-kine-backup.timer
```

`K3sDatastoreBackupStale` (`kubernetes/system/monitoring/silent-failure-alerts.yml`)
fires when the newest copy on the target is over 13 hours old or under 1 MiB.

## Restore

`DISASTER-RECOVERY.md`, section "3a. k3s datastore from the off-host copy". The copy
holds every non-Secret object in plain text; Secrets need the encryption key from
`k3s_secrets_encryption` (ADR-077).
