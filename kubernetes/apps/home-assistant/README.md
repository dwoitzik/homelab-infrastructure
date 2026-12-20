# Home Assistant

Smart-home hub. Since ADR-092 it runs on `rpi-srv-02` as a Docker container
(`ansible/roles/home_assistant`), next to the Thread border router and Matter server
(ADR-090). This directory only carries what k3s still provides for it:

- the `home-assistant` Service with a static EndpointSlice to `10.0.20.3:8123`, used by
  the `ha-final` IngressRoute (Traefik, CrowdSec; HA's own login with TOTP, no
  Authelia so the Companion app works, see ADR-092) in
  `kubernetes/system/apps-ingressroute.yml`;
- the `home-assistant-backup` PVC (nfs-client) plus a `pause` pod that mounts it, so
  Velero takes the backup copies daily and offsite;
- the `thread-matter-backup` PVC, mounted by the same pod, for the nightly archive of the
  Matter fabric and Thread dataset (`ansible/roles/thread_matter`, README "Restore").

## Deploy

```bash
ansible-playbook ansible/site.yml --limit rpi-srv-02 --tags home_assistant
```

`configuration.yaml` comes from the role. Automations, scripts, helpers, dashboards and
integrations are managed in the UI and live in `/mnt/ssd/home-assistant/config`.

## Presence

`person.david` follows `device_tracker.handy_wlan`, fed by `wlan-presence.service` on the
Pi (devolo adapters plus FritzBox Wi-Fi, see ADR-092). `journalctl -u wlan-presence`
shows each change and every gap over a minute ("phone seen again after Ns"), which is
the data to tune the three-minute away threshold against; `WlanPresenceStale` fires
when a source stops answering.

## Backups

HA's own automatic backup (Settings > System > Backups) runs at 03:45 into
`/config/backups`, keeps seven and is encrypted with `vault_home_assistant_backup_password`
(Ansible Vault); a restore needs that key. `home-assistant-backup.timer` on the Pi copies them
to the NFS volume at 04:15; Velero's `daily-backup` (05:00) and `daily-offsite` pick
them up. `HomeAssistantBackupStale` fires when HA's newest backup is older than 36 hours,
`HomeAssistantBackupCopyStale` when the last successful copy is.

## Restore

1. Run the role on the target host (it starts an empty HA if the config is missing).
2. Take the newest `.tar` from the `home-assistant-backup` PVC
   (`/nfs-data/k8s-general/apps/home-assistant-backup` on `ct-srv-nfs-01`), or restore
   the PVC from Velero first if the NFS server is gone.
3. In the onboarding screen choose "Restore from backup" and upload it, or stop the
   container and unpack the tar's `homeassistant.tar.gz` into the config directory.

## Rollback to k3s

The old k3s Deployment and its `local-path` PVC were removed once HA had run on the Pi
for several days with daily backups landing in Velero. Moving back means a new
Deployment (image `ghcr.io/home-assistant/home-assistant`, `/config` on a PVC) restored
from the newest backup tar as above, then pointing the Service back at it: add the
selector and delete the `home-assistant-rpi-srv-02` EndpointSlice and any leftover
`endpoints/home-assistant` object, which the mirroring controller would otherwise keep
copying into a slice with a dead address. A tar of the last k3s config is kept in
`/nfs-data/archive-ha-k3s/` on `ct-srv-nfs-01`.
