# immich_library_backup

Nightly hard-linked snapshot of the Immich photo library from the Proxmox host to the
SSD on rpi-srv-02. The library lives on a USB stick bind-mounted into the NFS LXC;
Velero excludes the volume and vzdump skips bind mounts, so this is its only copy.

## What it sets up

On the Proxmox host (`pve_hosts` play):

- `rsync`, state directory `/var/lib/immich-library-backup` (0700) and a dedicated SSH
  key `/root/.ssh/immich_library_backup_ed25519`.
- On rpi-srv-02 (delegated): the key is authorized for
  `immich_library_backup_target_user` with
  `command="/usr/bin/rrsync <target root>",restrict`, so it can only rsync inside the
  mirror root. The Pi's ed25519 host key is pinned in `/root/.ssh/known_hosts`.
- `/usr/local/sbin/immich-library-backup.sh`: refuses to run when the source mount is
  missing or empty, then rsyncs the library into `snapshots/<YYYYmmdd-HHMMSS>/` with
  `--link-dest` against the previous snapshot (unchanged files cost no space, deletions
  stay recoverable for the retention window). `thumbs/` and `encoded-video/` are
  excluded because Immich regenerates them.
- `immich-library-backup.service` (oneshot, `Nice=10`, idle I/O class,
  `RequiresMountsFor=` the USB mount) and `immich-library-backup.timer`
  (`immich_library_backup_schedule`, default 01:30, up to 10 min random delay,
  `Persistent=true`).
- Metrics in `immich_library_backup.prom`: `immich_library_backup_success`,
  `immich_library_backup_last_run_timestamp_seconds`,
  `immich_library_backup_last_success_timestamp_seconds`,
  `immich_library_backup_bytes`.

Pruning old snapshots is done on the Pi by `immich_library_mirror_target`.

## Variables

| Variable                                      | Default                               |
| --------------------------------------------- | ------------------------------------- |
| `immich_library_backup_source`                | `/mnt/pve/usb-immich/immich-library`  |
| `immich_library_backup_source_mount`          | `/mnt/pve/usb-immich`                 |
| `immich_library_backup_schedule`              | `*-*-* 01:30:00`                      |
| `immich_library_backup_target_inventory_host` | `rpi-srv-02`                          |
| `immich_library_backup_target_user`           | `immich-backup`                       |
| `immich_library_backup_target_root`           | `/mnt/ssd/immich-library`             |
| `immich_library_backup_excludes`              | `/thumbs/`, `/encoded-video/`         |

`immich_library_backup_retention_days` is defined here but pruning uses
`immich_library_mirror_target_retention_days` on the Pi.

## Deploy

Part of the `pve_hosts` play; the key authorization is delegated to rpi-srv-02. The
Pi's play (`immich_library_mirror_target`) must have run first, so the target user
exists.

```sh
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags immich_library_backup --check
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags immich_library_backup
```

## Verify

```sh
systemctl list-timers immich-library-backup.timer
systemctl start immich-library-backup.service && journalctl -u immich-library-backup.service
cat /var/lib/node_exporter/textfile_collector/immich_library_backup.prom
```

`ImmichLibraryBackupStale` (`kubernetes/system/monitoring/silent-failure-alerts.yml`)
fires when there was no successful run for 36 h.

## Restore

Copy the newest snapshot from `/mnt/ssd/immich-library/snapshots/<date>/` on rpi-srv-02
back to the library path, start Immich, then run the thumbnail and video transcoding
jobs (Administration > Jobs) to rebuild `thumbs/` and `encoded-video/`. See
`DISASTER-RECOVERY.md`.

## Dependencies

`immich_library_mirror_target` (rpi-srv-02), `node_exporter_native` (textfile
collector). No Vault secrets: the SSH key is generated on the host.
