# critical_state_backup_target

Receiving side of [critical_state_backup](../critical_state_backup/README.md) on
`rpi-srv-02`: the user and SSD directory the Vault snapshot and Postgres dumps land
in, pruning, and the freshness metrics.

## What it sets up

- System user `critical-state-backup` (home `/var/lib/critical-state-backup`). Its
  `authorized_keys` entry is written by `critical_state_backup`, which owns the key.
- `/mnt/ssd/critical-state`, owned by `critical-state-backup`, mode `0700`. The dumps
  hold application data in plain text; the Vault snapshot is sealed by Vault's own
  barrier key.
- `/usr/local/sbin/critical-state-backup-check.sh`, root cron every 15 minutes:
  - deletes run directories older than 7 days, but always keeps the 3 newest runs;
  - writes `critical_state_backup.prom` to the node_exporter textfile collector:
    `critical_state_backup_file_timestamp_seconds{volume,file}` and
    `critical_state_backup_file_bytes{volume,file}` for the newest copy of each file,
    and `critical_state_backup_runs`. The timestamp is the source file's mtime
    (`rsync -t`), so it is the age of the dump, not of the copy.

`CriticalStateCopyStale` alerts on these metrics.

## Key variables

| Variable                                      | Default                                        |
| --------------------------------------------- | ---------------------------------------------- |
| `critical_state_backup_target_user`           | `critical-state-backup`                        |
| `critical_state_backup_target_root`           | `/mnt/ssd/critical-state`                      |
| `critical_state_backup_target_retention_days` | `7`                                            |
| `critical_state_backup_target_keep_min`       | `3`                                            |
| `critical_state_backup_target_textfile_dir`   | `/opt/docker/node_exporter/textfile_collector` |

User and root must match the sender's `critical_state_backup_target_user` and
`critical_state_backup_target_root`.

## Deploy

Runs before the sender's play in `site.yml`.

```sh
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags critical_state_backup_target --check
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags critical_state_backup_target
```

## Verify

```sh
sudo ls /mnt/ssd/critical-state
cat /opt/docker/node_exporter/textfile_collector/critical_state_backup.prom
```

## Restore

The run directories are the restore source for `DISASTER-RECOVERY.md`, section
"5c. Vault snapshot and Postgres dumps from rpi-srv-02". Copy a run off the Pi as root:

```sh
sudo tar -C /mnt/ssd/critical-state -cf - <run> | ssh <dest> tar -xf -
```
