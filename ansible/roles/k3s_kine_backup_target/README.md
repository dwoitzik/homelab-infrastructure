# k3s_kine_backup_target

Receiving side of [k3s_kine_backup](../k3s_kine_backup/README.md) on `rpi-srv-02`:
the user and SSD directory the k3s datastore copies land in, pruning, and the
freshness metrics.

## What it sets up

- System user `kine-backup` (home `/var/lib/kine-backup`). Its `authorized_keys`
  entry is written by `k3s_kine_backup`, which owns the key.
- `/mnt/ssd/k3s-kine`, owned by `kine-backup`, mode `0700`.
- `/usr/local/sbin/k3s-kine-backup-check.sh`, root cron every 15 minutes:
  - deletes `state-*.db.zst` older than 14 days, but always keeps the 8 newest, so
    copies survive when the sender has stopped;
  - writes `k3s_kine_backup.prom` to the node_exporter textfile collector:
    `k3s_kine_backup_newest_timestamp_seconds`, `k3s_kine_backup_newest_bytes`,
    `k3s_kine_backup_copies`.

The metrics are measured here, so they report copies that actually arrived off-host.
`K3sDatastoreBackupStale` alerts on them.

## Key variables

| Variable                                | Default                                        |
| --------------------------------------- | ---------------------------------------------- |
| `k3s_kine_backup_target_user`           | `kine-backup`                                  |
| `k3s_kine_backup_target_root`           | `/mnt/ssd/k3s-kine`                            |
| `k3s_kine_backup_target_retention_days` | `14`                                           |
| `k3s_kine_backup_target_keep_min`       | `8`                                            |
| `k3s_kine_backup_target_textfile_dir`   | `/opt/docker/node_exporter/textfile_collector` |

User and root must match the sender's `k3s_kine_backup_target_user` and
`k3s_kine_backup_target_root`.

## Deploy

Runs before the sender's play in `site.yml`.

```sh
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags k3s_kine_backup_target --check
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags k3s_kine_backup_target
```

## Verify

```sh
sudo ls -l /mnt/ssd/k3s-kine
cat /opt/docker/node_exporter/textfile_collector/k3s_kine_backup.prom
```

## Restore

The copies are the restore source for `DISASTER-RECOVERY.md`, section "3a. k3s
datastore from the off-host copy". Read them as root; the directory is `0700`. If the
SSD is lost, the copies are gone with it; PBS's VM backup of the k3s server remains.
`docs/runbooks/rpi-srv-02-ssd-boot.md` covers the SSD itself.
