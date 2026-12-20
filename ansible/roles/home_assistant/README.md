# home_assistant

Home Assistant on `rpi-srv-02`, next to the Thread border router and Matter server,
independent of Proxmox ([ADR-092](../../../docs/decisions/ADR-092-home-assistant-on-rpi-srv-02.md)).
Also copies HA's own backups to a Velero-backed volume and runs a Wi-Fi presence
reporter. Runs on `rpi-srv-02` from `site.yml`.

## What it sets up

Home Assistant:

- Docker Compose project in `/opt/home-assistant`: container `home-assistant`
  (digest-pinned image), host network, `mem_limit` from `home_assistant_memory`,
  healthcheck on `/manifest.json`, `autoheal` label.
- Config directory `/mnt/ssd/home-assistant/config` on the SSD. Only `configuration.yaml`
  comes from the role (HTTP port, `trusted_proxies` = the k3s nodes, since Traefik's
  traffic is SNATed to the node address). Automations, scripts, scenes, helpers and
  dashboards stay UI-managed; empty `automations.yaml`, `scripts.yaml` and `scenes.yaml`
  are created if missing.

Backup copy:

- NFS mount of `home_assistant_backup_nfs_export` at `/mnt/home-assistant-backup`
  (automount, `nofail`): the `apps/home-assistant-backup` PVC, which Velero backs up daily
  and offsite.
- `home-assistant-backup.timer` (daily 04:15, `home_assistant_backup_time`) runs
  `/usr/local/bin/home-assistant-backup.sh`: `rsync -a --delete` of `<config>/backups/`
  to the mount, then writes `home_assistant_backup.prom` to the node_exporter textfile
  collector.

WLAN presence:

- `wlan-presence.service` runs `files/wlan-presence.py` in a venv under
  `/opt/home-assistant/presence`. It asks the devolo Wi-Fi adapters and the FritzBox
  (TR-064) for the owner's phone and reports it to HA through `device_tracker.see` as
  `device_tracker.handy_wlan`. Writes `wlan_presence.prom` to the textfile collector.
  Settings, including the HA token and passwords, are in `wlan-presence.env` (mode 0600).

## Deploy

```sh
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags home_assistant --check --diff
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags home_assistant
```

To upgrade HA, bump `home_assistant_image` in `defaults/main.yml` and rerun.

## Verify

```sh
docker ps --filter name=home-assistant              # healthy
systemctl list-timers home-assistant-backup.timer
systemctl status wlan-presence
```

Alerts in `kubernetes/system/monitoring/thread-matter-alerts.yml`: `HomeAssistantDown`,
`HomeAssistantBackupStale`, `HomeAssistantBackupCopyStale`, `WlanPresenceStale`.

## Restore

HA's backup schedule is configured inside HA, not here. To rebuild: run this role on the
target host, copy the newest backup tar from the `home-assistant-backup` PVC (or from
Velero), and restore it in HA's onboarding screen.

## Dependencies

- `docker` role, `rpi_optimize` (SSD mount, host firewall rule for 8123 from the k3s
  nodes), and the NFS server export.
- `kubernetes/apps/home-assistant` for the Traefik route and the backup PVC.
- Ansible Vault: `vault_home_assistant_token`, `vault_home_assistant_phone_macs`,
  `vault_devolo_password`, `vault_fritzbox_password`.
