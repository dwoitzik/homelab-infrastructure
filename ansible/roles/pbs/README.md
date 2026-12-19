# pbs

Proxmox Backup Server, installed natively on the Proxmox host, plus the schedule of
the nightly vzdump job, the weekly verify job and metrics for GC and verify results.

## Hosts and deploy

`mgmt_nodes` play in `site.yml` (pve-mgmt-01).

```sh
cd ansible && ansible-playbook site.yml --limit mgmt_nodes --tags pbs --check
cd ansible && ansible-playbook site.yml --limit mgmt_nodes --tags pbs
```

## What it sets up

- Removes the Proxmox enterprise repositories, adds the `pbs-no-subscription` repo
  (deb822, signed by the pinned Proxmox release key) and installs
  `proxmox-backup-server`.
- vzdump job `pbs_vzdump_job_id` (`nightly-backup` in `/etc/pve/jobs.cfg`): only its
  schedule is enforced (`pbs_vzdump_schedule`, daily 03:00). The job itself is created
  by hand, because the Terraform provider cannot express all guests but one.
- PBS verify job `pbs_verify_job_id` (`weekly-verify`) on datastore `pbs_datastore`:
  created or kept at `pbs_verify_schedule` (Sunday 06:30), `--ignore-verified true`,
  `--outdated-after pbs_verify_outdated_after_days` (30), so a run only reads new
  chunks.
- `/usr/local/sbin/pbs-job-metrics.py`, cron every 15 min: writes `pbs_jobs.prom` to
  the textfile collector with `pbs_gc_last_run_ok`,
  `pbs_gc_last_run_end_timestamp_seconds`, `pbs_gc_pending_bytes`,
  `pbs_verify_job_last_run_ok`, `pbs_verify_job_last_run_end_timestamp_seconds` and
  `pbs_snapshots{verify_state=ok|failed|none}`. While a GC or verify task is running
  it keeps the previous values.
- Google Drive offsite sync: `/root/.config/rclone/pbs-offsite.conf` and
  `/usr/local/bin/pbs-to-gdrive.sh` are deployed, but the cron job is kept absent on
  purpose (Drive quota too small). See the amendment in
  [ADR-004](../../../docs/decisions/ADR-004-backup-strategy.md).

Alerts: `PBSGarbageCollectionFailed`, `PBSVerifyFailed` and `PBSVerifyStale` in
`kubernetes/system/monitoring/silent-failure-alerts.yml`. The per-guest backup health
check (`pve_pbs_backup_healthy`) is a vzdump hook from `pve_power`.

## Variables

| Variable                         | Default                                     |
| -------------------------------- | ------------------------------------------- |
| `pbs_datastore`                  | `Local-Backups`                             |
| `pbs_vzdump_job_id`              | `nightly-backup`                            |
| `pbs_vzdump_schedule`            | `*-*-* 03:00:00`                            |
| `pbs_verify_job_id`              | `weekly-verify`                             |
| `pbs_verify_schedule`            | `sun 06:30`                                 |
| `pbs_verify_outdated_after_days` | `30`                                        |
| `pbs_textfile_dir`               | `/var/lib/node_exporter/textfile_collector` |

## Verify

```sh
pvesh get /cluster/backup/nightly-backup
proxmox-backup-manager verify-job list
cat /var/lib/node_exporter/textfile_collector/pbs_jobs.prom
```

## Restore and rebuild

On a rebuilt host, create the vzdump job by hand first, then run the role. The job
settings are in `DISASTER-RECOVERY.md`, section 6. For restoring guests to inspect
their data (scratch VMIDs, `onboot=0`, not booted) see section 2 of the same file.

## Dependencies

Vault (`group_vars/all/vault.yml`): `pbs_rclone_gdrive_token`, `pbs_healthcheck_url`
(both only used by the disabled offsite sync). `node_exporter_native` serves the
metrics.
