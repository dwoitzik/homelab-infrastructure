# pve_host_backup

Daily backup of the Proxmox host's own configuration to Garage S3. PBS's nightly job
backs up VMs and containers, never the hypervisor's config.

## What it sets up

On `pve_hosts`:

- `rclone` with `/root/.config/rclone/rclone.conf` (0600), remote `garage` pointing at
  `pve_host_backup_garage_endpoint`.
- `/usr/local/bin/backup-pve-config.sh`: tars the existing paths of
  `pve_host_backup_paths` (`/etc/pve`, `/etc/network/interfaces`,
  `/etc/network/interfaces.d`, `/etc/hosts`, `/etc/hostname`, `/etc/fstab`), uploads
  `pve-host-config-<UTC timestamp>.tar.gz` to the `pve-host-config` bucket, then deletes
  objects older than `pve_host_backup_retention_days` (30). Pruning only runs after a
  successful upload.
- After the upload it copies the archive and a tarball of the whole `terraform-state`
  bucket (read with the runner's state key) to `/var/lib/host-state` and rsyncs that to
  rpi-srv-02, `/mnt/ssd/host-state` (user `host-state-backup`, write-only `rrsync`, own
  key `/root/.ssh/host_state_backup_ed25519`), keeping the newest
  `pve_host_backup_copy_keep` (14) of each. Both otherwise live only in Garage on the
  archive disk. `host_state_copy_last_success_timestamp_seconds` feeds
  `HostStateCopyStale`; the Pi's offsite restic run takes the directory further.
- On success it writes `pve_config_backup_last_success_timestamp_seconds` to
  `pve_config_backup.prom` in the textfile collector.
- `pve-config-backup.service` (oneshot) and `pve-config-backup.timer`: daily 04:00, one
  hour after the PBS job, `Persistent=true`, up to 5 min random delay.

## Variables

| Variable                          | Default                                     |
| --------------------------------- | ------------------------------------------- |
| `pve_host_backup_bucket`          | `pve-host-config`                           |
| `pve_host_backup_paths`           | see above                                   |
| `pve_host_backup_retention_days`  | `30`                                        |
| `pve_host_backup_textfile_dir`    | `/var/lib/node_exporter/textfile_collector` |

## Deploy

```sh
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags pve_host_backup --check
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags pve_host_backup
```

## Verify

```sh
systemctl list-timers pve-config-backup.timer
systemctl start pve-config-backup.service && journalctl -u pve-config-backup.service
rclone ls garage:pve-host-config
```

`PveConfigBackupStale` (`kubernetes/system/monitoring/silent-failure-alerts.yml`) fires
after 36 h without a successful upload.

## Restore

Download an archive (`rclone copy garage:pve-host-config/<name> .`), list it with
`tar -tzf` and extract the files needed. Paths are stored relative to `/`, for example
`etc/network/interfaces`.

## Dependencies

Vault: `vault_pve_host_backup_garage_key_id`, `vault_pve_host_backup_garage_secret`.
Garage must be reachable at the endpoint. `node_exporter_native` serves the metric.
Shares the host with `pbs`, which uses its own rclone config file
(`pbs-offsite.conf`) so the two do not overwrite each other.
