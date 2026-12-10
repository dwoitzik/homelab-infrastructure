# redis

Single-instance Redis StatefulSet, used by Authelia for session storage. Not a
Helm-chart deployment — plain hand-written manifests, since this is a single small
instance with no need for the Bitnami/operator machinery.

## Deployment

`redis.yml` (headless Service + StatefulSet) is synced by the `redis-manifests`
Application, which `system-app-bootstrap` renders from `manifests-application.yml`.

## How to restore

Nothing to restore. Redis runs with `--appendonly yes` on an `nfs-client` PVC, so
sessions survive a pod restart, but the data is only Authelia sessions: losing the
volume means every user re-authenticates once.

## Dependencies

None. Authelia depends on this.
