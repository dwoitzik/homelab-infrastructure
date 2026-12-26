# ADR-097: Patch the phone's YouTube apps nightly in the cluster

**Date:** 2026-12-25
**Status:** Accepted. Installing moved from Obtainium to a cluster job in ADR-098.

## Context

YouTube and YouTube Music on the phone are patched with Morphe. Every patch release meant
opening the manager app, patching and confirming the install. The manager never starts a
patch run by itself.

## Options

- **Trigger the manager on the phone.** Its batch intent only opens a preview and still
  needs a tap.
- **Drive the phone from a PC.** Works only while the phone is plugged in and unlocked.
- **Patch in the cluster, install with Obtainium.** Morphe ships a command line version,
  and Obtainium already updates other apps on the phone.

## Decision

A CronJob patches with the command line version and publishes to private Gitea releases.

- The job signs with the key the manager created on the phone, so the installed apps update
  in place and keep their data.
- Three containers share the work: only the patch step mounts the signing key, only fetch
  and publish mount the Gitea token.
- Morphe's tool and patches are taken from the latest stable release and checked against the
  digest GitHub reports. They are not pinned through Renovate, since following them is the
  purpose of the job.
- Original APKs are stored by hand in Gitea. APK mirror sites are not used automatically:
  the one with a usable download interface has shipped modified apps before.
- A separate Gitea user owns the repositories, so the token on the phone cannot read any
  other private repository.

## Trade-offs

- A compromised Morphe release would run in the pod with the signing key at hand. The
  manager on the phone carries the same risk.
- Patches drop old app versions over time. The job then fails and needs a newer original.
- The release paths of three repositories skip Authelia and rely on Gitea's token check.

## Rollback

Delete `kubernetes/apps/morphe/` and the extra route in
`kubernetes/system/apps-ingressroute.yml`. The manager app on the phone still has the same
key and can take over again.
