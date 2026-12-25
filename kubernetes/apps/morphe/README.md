# Morphe

Nightly job that re-patches YouTube and YouTube Music with the current
[Morphe](https://github.com/MorpheApp) patches, signs them with the phone's own key and
publishes them as private Gitea releases. Obtainium on the phone installs them from there.
Background: [ADR-097](../../../docs/decisions/ADR-097-nightly-morphe-patching.md).

```mermaid
flowchart LR
  GH[Morphe releases on GitHub] --> F[fetch]
  O[morphe-bot/originals] --> F
  F --> P[patch and sign] --> U[publish]
  U --> R[morphe-bot/youtube and ytmusic]
  R -->|LAN, read token| Ob[Obtainium]
```

The job runs at 03:40. When the release for the current patches already exists it stops
after a few API calls. It keeps the two newest releases per app.

## Original APKs

Patches support a short list of app versions. The job takes the newest stored original that
the current patches support. When none is supported any more it fails, and the generic
CronJob alert reports it with the wanted versions in the `patch` log. Then add one:

1. Get the APK (a single APK, not a bundle) and check that `apksigner verify --print-certs`
   shows the same Google certificate as the stored original.
2. Create a release in `morphe-bot/originals` and attach the file as `<app>-<version>.apk`,
   for example `youtube-21.35.448.apk`.

## Run by hand

```bash
kubectl -n apps create job --from=cronjob/morphe morphe-manual
kubectl -n apps logs -f job/morphe-manual --all-containers
```

## Access

- `morphe-bot` is a local Gitea user that owns only these three private repositories. Its
  password is random and was discarded; it is used through tokens only.
- Token `cronjob` (`write:repository`): `vault_morphe_gitea_token`.
- Token `phone` (`read:repository`): entered in Obtainium, not stored anywhere else.
- `git.woitzik.dev` lets GET requests for these repositories' release API and downloads
  through without Authelia, because Obtainium cannot follow the redirect. Gitea still
  requires the token.

New token: `gitea admin user generate-access-token --username morphe-bot --token-name <name>
--scopes read:repository` in the Gitea pod.

## Restore

The releases and originals live in `gitea-data` (see `../gitea/README.md`). The signing
key is `vault_morphe_keystore_b64` in Ansible Vault; `ansible-playbook
ansible/morphe-secret.yml` recreates the Secret. Losing the key means uninstalling the apps
on the phone once, because Android only updates apps signed with the same key.
