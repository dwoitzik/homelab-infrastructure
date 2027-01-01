# ssd_wear_check

Monthly wear report for the Proxmox host's boot NVMe, posted straight to Discord from
the host. It does not depend on Prometheus, so it still reports when the monitoring
pipeline is down.

## What it sets up

- Packages: `smartmontools`, `jq`, `curl`.
- `/usr/local/bin/ssd-wear-check.sh`: reads `smartctl -a -j` for
  `ssd_wear_check_device` and posts `percentage_used`, `available_spare`,
  `media_errors`, data written and a wear projection to Discord. The projection uses
  the previous reading in `/var/lib/ssd-wear-check/state.json`, so it needs two runs.
  - **WARNING** (no ping, `NVMeWearWarning` already reported it): `percentage_used` at or
    above the warning threshold, or spare below its warning threshold.
  - **CRITICAL** (`@here`): `percentage_used` at or above the critical threshold, spare
    below its critical threshold, any media error, or a SMART critical warning other than 4
    (rated endurance nearly used up). The message points to the replacement trigger section in
    `docs/HARDWARE.md`.
  - A drive that reports itself as failing still gets its report; only unreadable SMART data
    fails the unit.
- `ssd-wear-check.service` (oneshot) and `ssd-wear-check.timer`: 1st of the month,
  07:00, `Persistent=true`, up to 5 min random delay.
- `/root/.secrets/ssd_wear_check_discord_webhook_url` (0600).

The thresholds match the `NVMeWearWarning`/`NVMeWearCritical` alerts in
`kubernetes/system/monitoring/hardware-temp-alerts.yml`.

## Variables

| Variable                              | Default        |
| ------------------------------------- | -------------- |
| `ssd_wear_check_device`               | `/dev/nvme0n1` |
| `ssd_wear_check_warning_pct`          | `80`           |
| `ssd_wear_check_critical_pct`         | `120`          |
| `ssd_wear_check_warning_spare_below`  | `50`           |
| `ssd_wear_check_critical_spare_below` | `90`           |

## Deploy

Part of the `pve_hosts` play in `site.yml`.

```sh
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags ssd_wear_check --check
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags ssd_wear_check
```

## Verify

```sh
systemctl list-timers ssd-wear-check.timer
systemctl start ssd-wear-check.service   # posts a report now
journalctl -u ssd-wear-check.service
```

## Dependencies

Vault: `vault_pve_host_alerts_discord_webhook_url`.
