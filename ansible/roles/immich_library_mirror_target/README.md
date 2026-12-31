# immich_library_mirror_target

Receiving side of `immich_library_backup`: the user, directories and snapshot pruning
on the SSD of rpi-srv-02 that hold the Immich library snapshots.

## What it sets up

- System user `immich_library_mirror_target_user` (`immich-backup`), home
  `/var/lib/immich-backup`.
- `immich_library_mirror_target_root` and its `snapshots/` subdirectory, owned by that
  user, mode 0750.
- Cron job `immich-library-mirror-prune` (05:15 daily, as that user): deletes snapshot
  directories older than `immich_library_mirror_target_retention_days`. The newest
  snapshot is never deleted. Snapshots are hard-linked, so deleting one frees only data
  no newer snapshot still references.

The SSH key itself is authorized by `immich_library_backup`, which owns it, with
`rrsync` limiting it to the mirror root.

## Variables

| Variable                                        | Default                   |
| ----------------------------------------------- | ------------------------- |
| `immich_library_mirror_target_user`             | `immich-backup`           |
| `immich_library_mirror_target_root`             | `/mnt/ssd/immich-library` |
| `immich_library_mirror_target_retention_days`   | `7`                       |
| `immich_library_mirror_target_reserved_percent` | `1`                       |

Keep `immich_library_backup_target_user` and `immich_library_backup_target_root` in
`immich_library_backup` in step with these.

## Deploy

Own play in `site.yml` (`hosts: rpi-srv-02`). Run it before `immich_library_backup`
on a fresh Pi, since that role authorizes its key for the user created here.

```sh
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags immich_library_mirror_target --check
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags immich_library_mirror_target
```

## Verify

```sh
ls -1 /mnt/ssd/immich-library/snapshots/
sudo crontab -l -u immich-backup
```

`ImmichMirrorSSDFull` (`kubernetes/system/monitoring/silent-failure-alerts.yml`) fires
when `/mnt/ssd` is over 90% full. Lower `immich_library_backup_large_file_limit_mib` in
`immich_library_backup` then, so more files go to the archive pool instead.

## Restore

See `immich_library_backup` and `DISASTER-RECOVERY.md`.

## Dependencies

`rpi_optimize` mounts the SSD at `/mnt/ssd` (`rpi_optimize_ssd_mount`). No secrets.
