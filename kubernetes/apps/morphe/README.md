# Morphe

Nightly job that re-patches YouTube and YouTube Music with the current
[Morphe](https://github.com/MorpheApp) patches, signs them with the phone's own key and
publishes them as private Gitea releases. A second job installs them on the phone over
wireless debugging. Background:
[ADR-097](../../../docs/decisions/ADR-097-nightly-morphe-patching.md) and
[ADR-098](../../../docs/decisions/ADR-098-install-phone-apps-over-wireless-debugging.md).

```mermaid
flowchart LR
  GH[Morphe releases on GitHub] --> F[fetch]
  O[morphe-bot/originals] --> F
  F --> P[patch and sign] --> U[publish]
  U --> R[morphe-bot/youtube and ytmusic]
  R --> I[morphe-install] -->|adb over TLS, home WLAN| Ph[Phone]
```

The job runs at 03:40. When the release for the current patches already exists it stops
after a few API calls. It keeps the two newest releases per app.

## Installing on the phone

`morphe-install` runs every two hours from 03:55 to 01:55. Without a pending release it stops
at once, except for the 03:55 run, which always connects: Android forgets an adb key that
was not used for a week. A pending release is installed only while the screen is off and the
app is not playing. The job then writes `installed` into the release text.

It fails, and the generic CronJob alert fires, when an install is refused or a release waits
for more than three days. Check in this order:

1. The phone is in the 5 GHz home WLAN and still has the address in `PHONE` (`morphe.yml`),
   which is reserved in the FritzBox. In the 2.4 GHz network it uses another MAC and so
   another address, and the job waits until it is back.
2. Developer options, Wireless debugging is on. Android switches it off in other networks
   and on again at home, if "Always allow on this network" was chosen.
3. `morphe@homelab` is listed there as a paired device. If not, pair again:

```bash
# On the phone: Wireless debugging, Pair device with pairing code
ansible-vault view ansible/group_vars/all/vault.yml   # vault_morphe_adb_key -> ~/.android/adbkey
adb pair <phone address>:<port shown> <code shown>
```

Removing the paired device on the phone revokes the homelab's access.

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
kubectl -n apps create job --from=cronjob/morphe-install morphe-install-manual
```

## Access

- `morphe-bot` is a local Gitea user that owns only these three private repositories. Its
  password is random and was discarded; it is used through tokens only.
- Token `cronjob` (`write:repository`): `vault_morphe_gitea_token`.
- Token `phone` (`read:repository`): entered in Obtainium, not stored anywhere else.
  Obtainium only serves as a manual fallback.
- adb key `vault_morphe_adb_key`, in the Secret `morphe-adb` that only `morphe-install`
  mounts. It gives full debugging access to the phone.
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
