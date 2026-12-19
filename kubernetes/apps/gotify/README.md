# Gotify

Self-hosted push-notification server (`gotify.woitzik.dev`).

## Storage

Single `nfs-client` PVC — SQLite database of registered apps/clients and message
history.

## How to restore

Standard PVC swap-restore: scale to 0, mount the PVC via a throwaway pod, copy
preserved data in, scale back up.

## Version 3 notes

- Gotify 3 stores application and client tokens hashed. A token is shown once,
  when it is created or rotated (`PUT /application/{id}/security`); it can no
  longer be read back from the UI or a `GET` endpoint, so save it in Vault when
  you create it.
- Configuration is env-only (`GOTIFY_*`); `config.yml` is no longer read.
- The 2.x to 3.x schema migration runs on first start and has no downgrade path.
  Rolling back to 2.x means restoring the pre-upgrade `gotify.db`, which is kept
  on the PVC as `gotify.db.pre-v3-backup`.
