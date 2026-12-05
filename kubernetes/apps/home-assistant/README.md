# Home Assistant

Smart-home hub. Since ADR-092 it runs on `rpi-srv-02` as a Docker container
(`ansible/roles/home_assistant`), next to the Thread border router and Matter server
(ADR-090). This directory only carries what k3s still provides for it:

- the `home-assistant` Service with a static EndpointSlice to `10.0.20.3:8123`, used by
  the `ha-final` IngressRoute (Traefik, CrowdSec, Authelia) in
  `kubernetes/system/apps-ingressroute.yml`;
- the `home-assistant-backup` PVC (nfs-client) plus a `pause` pod that mounts it, so
  Velero takes the backup copies daily and offsite;
- the old Deployment at `replicas: 0` and its `local-path` PVC, kept as the rollback.

## Deploy

```bash
ansible-playbook ansible/site.yml --limit rpi-srv-02 --tags home_assistant
```

`configuration.yaml` comes from the role. Automations, scripts, helpers, dashboards and
integrations are managed in the UI and live in `/mnt/ssd/home-assistant/config`.

## Backups

HA's own automatic backup (Settings > System > Backups) runs nightly into
`/config/backups` and keeps seven. `home-assistant-backup.timer` on the Pi copies them
to the NFS volume at 04:15; Velero's `daily-backup` (05:00) and `daily-offsite` pick
them up. `HomeAssistantBackupStale` fires when the newest copy is older than 36 hours.

## Restore

1. Run the role on the target host (it starts an empty HA if the config is missing).
2. Take the newest `.tar` from the `home-assistant-backup` PVC
   (`/nfs-data/k8s-general/apps/home-assistant-backup` on `ct-srv-nfs-01`), or restore
   the PVC from Velero first if the NFS server is gone.
3. In the onboarding screen choose "Restore from backup" and upload it, or stop the
   container and unpack the tar's `homeassistant.tar.gz` into the config directory.

## Rollback to k3s

Scale `deploy/home-assistant` back to 1 in Git, restore the Service selector
(`app: home-assistant`) and delete the EndpointSlice. The `home-assistant-config` PVC
holds the config as of 2026-12-05.
