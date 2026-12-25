# Linkding

Self-hosted bookmark manager (`links.woitzik.dev`).

## Auth

Single sign-on: Traefik's Authelia middleware sets `Remote-User`, and the app trusts it.
The user is created on the first visit. The `admin` account is only for the Django admin.

## Storage

Single `nfs-client` PVC — SQLite database of bookmarks/tags.

## How to restore

Standard PVC swap-restore: scale to 0, mount the PVC via a throwaway pod, copy
preserved data in, scale back up.
