# changedetection.io

Website change monitoring (`changedetection.woitzik.dev`), behind the CrowdSec
bouncer and Authelia middlewares on Traefik.

## Deploy

Plain manifests in this directory, picked up by the `homelab-apps` ApplicationSet
like every other `kubernetes/apps/*` directory. Single replica, port 5000, image
pinned by tag and digest.

Ingress is default-deny; `kubernetes/system/monitoring/netpol-ingress-changedetection.yml`
only lets Traefik reach port 5000.

## Storage

Single `nfs-client` PVC `changedetection-data` (2Gi), mounted at `/datastore`: the
watch list, snapshots of every watched page, and the app settings.

## Backup and restore

The namespace is covered by the Velero `daily-backup` schedule (filesystem backup,
7-day retention). It is not in the `daily-offsite` R2 schedule.

Restore with a Velero restore of the `changedetection` namespace, or the standard
PVC swap-restore: scale to 0, mount the PVC via a throwaway pod, copy preserved data
in, scale back up.
