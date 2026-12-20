# Gitea

Self-hosted git hosting at `https://git.woitzik.dev` (behind Authelia, two factor). Its
main job is a pull mirror of the GitHub repositories, so the code survives losing the
GitHub account.

## Storage

Single PVC `gitea-data` (`local-path`, 10Gi): the SQLite database at
`/data/gitea/gitea.db`, repositories under `/data/git/repositories`, avatars, and the SSH
host keys under `/data/ssh`.

## Backup

Velero backs up the whole PVC with file-system backup: `daily-backup` (Garage, 05:00 UTC,
kept 7 days) and `daily-offsite` (R2, 04:00 UTC, kept 3 days). The files are copied while
Gitea runs, so the live `gitea.db` in a backup can be torn mid-write. A Velero pre-backup
hook on the pod (annotations in `gitea.yml`) therefore writes a consistent copy first:
`sqlite3 .backup` to `/data/backup/gitea.db.tmp`, `PRAGMA integrity_check`, then a rename
to `/data/backup/gitea.db`. It runs as user `git`, so no root-owned files end up on the
volume. If the hook fails, the previous copy stays and the backup ends `PartiallyFailed`,
which the Velero alerts report.

Repositories are plain git objects and packs, which a file copy handles fine; the GitHub
mirrors can also be fetched again.

Run the hook by hand (same command as the annotation):

```bash
kubectl -n apps exec deploy/gitea -c gitea -- su-exec git:git sh -c "mkdir -p /data/backup && \
  sqlite3 /data/gitea/gitea.db '.timeout 30000' '.backup /data/backup/gitea.db.tmp' && \
  sqlite3 /data/backup/gitea.db.tmp 'PRAGMA integrity_check' | grep -qx ok && \
  mv /data/backup/gitea.db.tmp /data/backup/gitea.db"
```

## Restore

The Deployment carries no `app` label itself, so a Velero restore selected by
`app=gitea` brings back the pod, its ReplicaSets and the PVC, not the Deployment.
Restore into a scratch namespace and copy the data over; that keeps the live PVC
untouched until the copy is known good.

1. Restore the backup into `gitea-restore` (Garage backups on `default`, R2 on
   `r2-offsite`, both visible as `backups.velero.io` in `velero`):

   ```yaml
   apiVersion: velero.io/v1
   kind: Restore
   metadata:
     name: gitea-restore
     namespace: velero
   spec:
     backupName: <daily-backup-...>
     includedNamespaces: [apps]
     labelSelector:
       matchLabels:
         app: gitea
     namespaceMapping:
       apps: gitea-restore
   ```

   The restored pod stays in `CreateContainerConfigError` (no `gitea-secrets` in that
   namespace), which is fine: Velero's init container still fills the PVC. Wait for
   `kubectl -n velero get podvolumerestores -l velero.io/restore-name=gitea-restore`
   to show `Completed`, then `kubectl -n gitea-restore scale rs --all --replicas=0`.
2. Mount `gitea-data` in both namespaces with a throwaway pod each (`gitea/gitea` image,
   `sleep`), after turning off auto-sync on the `gitea` Application and scaling
   `deploy/gitea` in `apps` to 0 (see `DISASTER-RECOVERY.md` section 5 on the
   ApplicationSet re-enabling auto-sync).
3. Copy the volume, then put the consistent database copy in place of the live one:

   ```bash
   kubectl -n gitea-restore exec <src> -- tar -C /data --exclude=./.velero -cf - . \
     | kubectl -n apps exec -i <dst> -- tar -C /data -xpf -
   kubectl -n apps exec <dst> -- sh -c 'rm -f /data/gitea/gitea.db-journal \
     && cp -p /data/backup/gitea.db /data/gitea/gitea.db \
     && sqlite3 /data/gitea/gitea.db "PRAGMA integrity_check; SELECT count(*) FROM repository;"'
   ```

4. Delete the throwaway pods, scale `deploy/gitea` back to 1, re-enable auto-sync and
   check the web UI: sign-in over Authelia, the repository list, a mirror's last sync.
   Then `kubectl delete namespace gitea-restore`.

## Login

Accounts come only from Authelia over OIDC (client `gitea` in
`kubernetes/apps/authelia/configmap.yml`, only the argon2 hash is in git). Members of the
Authelia group `admins` are Gitea admins. Local registration and the OpenID 2.0 login are
off; the first OIDC login creates the account.

The OIDC login source lives in Gitea's database, not in the manifest. After a rebuild
without a restore, or to rotate the client secret, generate a new secret and hash
(`authelia crypto hash generate argon2 --random --random.length 64 --random.charset
alphanumeric` in the Authelia pod), put the digest into the `gitea` client, and set the
plaintext in Gitea:

```bash
kubectl -n apps exec -i deploy/gitea -c gitea -- sh -c 'read -r S; gitea admin auth add-oauth \
  --name Authelia --provider openidConnect --key gitea --secret "$S" \
  --auto-discover-url https://auth.woitzik.dev/.well-known/openid-configuration \
  --scopes "openid profile email groups" --group-claim-name groups --admin-group admins \
  --skip-local-2fa' < secret.txt
```

For a rotation use `gitea admin auth update-oauth --id <id> --secret ...`
(`gitea admin auth list` shows the id).

## GitHub mirrors

Every public, non-fork repository of the GitHub account is a pull mirror owned by the
Authelia admin user (interval 8h, private in Gitea). Add a new one in the UI under
*New Migration > GitHub* and tick *This repository will be a mirror*. Private GitHub
repositories are copied by the `github-mirror` CronJob (`github-mirror.yml`, every six
hours): it fetches each one over SSH on port 443 with its own read-only deploy key and
pushes branches and tags to the private Gitea repository of the same name.

Add a private repository:

1. `ssh-keygen -t ed25519 -N "" -f key` and add `key.pub` as a read-only deploy key
   (`gh api -X POST repos/dwoitzik/<repo>/keys -f title=gitea-mirror -f key="$(cat key.pub)" -F read_only=true`).
2. Add the private key to the JSON in `vault_github_mirror_deploy_keys` (Ansible Vault),
   run `ansible-playbook ansible/github-mirror-secret.yml`.
3. Create the empty private repository in Gitea and add its name to `repos` in
   `github-mirror.yml`.

The CronJob's Gitea token (`vault_gitea_mirror_token`, user david, `write:repository`)
can only write repositories.

## Git over HTTPS

Authelia's forward auth sits in front of every path, so `git clone https://git.woitzik.dev/...`
from a command line fails at the Authelia redirect. Browse and download in the web UI, or
clone from inside the cluster (`http://gitea.apps.svc:3000`).
