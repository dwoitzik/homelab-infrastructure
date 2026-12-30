# pve_power

Power, ZFS, vzdump and LVM tuning for the Proxmox host, plus its host-side health
checks: the PBS backup health hook, the `pve-watchdog` ntfy alerts, NVMe SMART metrics
and daily TRIM. Reasoning for the values is in
[ADR-034](../../../docs/decisions/ADR-034-pve-host-power-and-reliability-tuning.md).

## Hosts and deploy

First role of the `pve_hosts` play in `site.yml`.

```sh
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags pve_power --check
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags pve_power
```

A change to the GRUB drop-in runs `update-grub`; it takes effect at the next reboot.
The role does not reboot the host.

## What it sets up

CPU:

- `linux-cpupower`; GRUB drop-in `/etc/default/grub.d/amd_pstate.cfg` with
  `amd_pstate=<pve_power_amd_pstate>`, and any `amd_pstate=` removed from
  `/etc/default/grub`.
- `pve-cpu-power.service` (oneshot at boot): governor `pve_power_cpu_governor` and EPP
  `pve_power_energy_perf_pref` on every CPU. Both are also applied live on each run.

Memory and storage:

- `/etc/modprobe.d/zfs.conf`: `zfs_arc_max`, `zfs_prefetch_disable`,
  `zfs_dirty_data_max`, `zfs_txg_timeout`, `zfs_vdev_async_write_max_active`. ARC max
  and the async write limit are also written to `/sys/module/zfs/parameters/` live
  (ADR-037, ADR-042).
- `vm.swappiness=5` in `/etc/sysctl.d/99-pve-power-swappiness.conf`; the older
  `/etc/sysctl.d/99-swappiness.conf` is removed.
- `pve_power_zram_size_mib` of zstd-compressed swap in RAM (`systemd-zram-generator`,
  priority 100), so the swap LV on the NVMe is only the overflow. `0` removes it.
- `/etc/lvm/lvm.conf`: `thin_pool_autoextend_threshold` raised to
  `pve_power_lvm_thin_autoextend_threshold` (ADR-044).
- `/etc/vzdump.conf` managed block: `bwlimit`, `ionice` and `tmpdir`. The tmpdir is the
  ZFS dataset `archive/vzdump-tmp` (mounted at `/mnt/pbs-storage/vzdump-tmp`, POSIX
  ACLs on), created by the role.
- `/usr/local/bin/fstrim-all.sh`, cron daily 04:30: `fstrim -a` on the host, `pct
  fstrim` on every container and `qm agent <id> fstrim` on every VM. Log:
  `/var/log/fstrim-all.log`.

Health checks:

- `/usr/local/bin/pbs-backup-healthcheck.sh`, registered as the vzdump `script:` hook.
  At `job-end` it checks the newest backup of every guest in `qm list`/`pct list`
  (minus the job's `exclude` list in `/etc/pve/jobs.cfg`) on storage
  `pve_power_pbs_healthcheck_storeid`: older than 26 h or smaller than 100 MiB is a
  failure. Failures go to ntfy; metrics `pve_pbs_backup_healthy`,
  `pve_pbs_backup_age_seconds{vmid}`, `pve_pbs_backup_size_bytes{vmid}` and
  `pve_pbs_backup_healthcheck_timestamp_seconds` go to `pbs_backup_health.prom`
  (ADR-052). Alerts: `PBSBackupUnhealthy`, `PBSBackupHealthcheckStale` in
  `kubernetes/system/monitoring/silent-failure-alerts.yml`.
- `/usr/local/bin/pve-watchdog.sh`, cron every 5 min, read-only, alerts via ntfy on:
  thin pool `pve/data` at or above 92%, CPU temperature at or above 90 C, load1 at or
  above 50 (90 while `vzdump` runs), LVM snapshots older than 7 days, kernel NVMe
  reset/timeout lines in the last 30 min, and `/tmp` not mode 1777 (ADR-053, ADR-056,
  ADR-058). Repeats back off 60, 120, 240, then every 480 min while the condition
  lasts; the state is cleared once it is gone. `touch /tmp/pve-maintenance-mode`
  suppresses alerts during planned bulk work; remove the file afterwards.
- `/usr/local/bin/smart-metrics.sh`, cron every 15 min: NVMe SMART data for
  `pve_power_smart_device` as `smart_device_healthy`, `smart_nvme_percentage_used`,
  `smart_nvme_available_spare_percent`, `smart_nvme_temperature_celsius`,
  `smart_power_on_hours`, `smart_nvme_data_units_written_total`,
  `smart_nvme_data_units_read_total`, `smart_nvme_media_errors_total` and
  `smart_nvme_critical_warning` in `smart_nvme.prom`.
- RAPL energy counters: group `rapl` (gid `rapl_group_gid` from
  `host_vars/pve-mgmt-01.yml`) and udev rule `95-rapl-group.rules` make
  `energy_uj` readable by that group (0440) instead of world-readable; already
  enumerated counters are fixed live.

## Variables

| Variable                                    | Default                        |
| ------------------------------------------- | ------------------------------ |
| `pve_power_cpu_governor`                    | `powersave`                    |
| `pve_power_energy_perf_pref`                | `balance_power`                |
| `pve_power_amd_pstate`                      | `active`                       |
| `pve_power_zfs_arc_max_bytes`               | `4294967296` (4 GiB)           |
| `pve_power_zfs_vdev_async_write_max_active` | `3`                            |
| `pve_power_vzdump_bwlimit_kbps`             | `51200`                        |
| `pve_power_vzdump_ionice`                   | `7`                            |
| `pve_power_vzdump_tmpdir`                   | `/mnt/pbs-storage/vzdump-tmp`  |
| `pve_power_lvm_thin_autoextend_threshold`   | `92`                           |
| `pve_power_pbs_healthcheck_storeid`         | `local-pbs`                    |
| `pve_power_pbs_healthcheck_min_size_mib`    | `100`                          |
| `pve_power_pbs_healthcheck_max_age_hours`   | `26`                           |
| `pve_power_watchdog_snapshot_max_age_days`  | `7`                            |
| `pve_power_watchdog_nvme_error_window_min`  | `30`                           |
| `pve_power_smart_device`                    | `/dev/nvme0n1`                 |

## Verify

```sh
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver
cat /sys/module/zfs/parameters/zfs_arc_max
grep -A4 'ANSIBLE MANAGED' /etc/vzdump.conf
crontab -l   # pve-watchdog, smart-metrics, fstrim-all
cat /var/lib/node_exporter/textfile_collector/smart_nvme.prom
```

## Dependencies

Vault: `vault_ntfy_topic` (watchdog and backup health alerts). `node_exporter_native`
serves the textfile metrics and joins the `rapl` group. The PBS job itself comes from
`pbs`.
