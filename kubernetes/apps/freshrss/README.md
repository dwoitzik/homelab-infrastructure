# FreshRSS

Self-hosted RSS reader (`rss.woitzik.dev`).

## Auth

Single sign-on: Traefik's Authelia middleware sets `Remote-User`, and the app trusts it.
On an empty data volume, `FRESHRSS_INSTALL` and `FRESHRSS_USER` install the app and create the
user. A second user needs `./cli/create-user.php --user <name>`.

## Storage

Single `nfs-client` PVC — feed subscriptions, read state, and its own SQLite/config
data all live here.

## How to restore

Standard PVC swap-restore: scale to 0, mount the PVC via a throwaway pod, copy
preserved data in, scale back up.
