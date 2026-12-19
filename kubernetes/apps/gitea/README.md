# Gitea

Self-hosted git hosting at `https://git.woitzik.dev` (behind Authelia, two factor). Its
main job is a pull mirror of the GitHub repositories, so the code survives losing the
GitHub account.

## Why there's no data to restore

Investigated as a genuine Tier-1 concern during the 2026-08-13 disaster recovery: the
local-path PVC's `gitea-data` was an empty skeleton (config template only, no `gitea.db`,
no repositories) with a stale mtime predating the disaster by weeks. Checked every
recovery avenue before concluding anything — the preserved pre-disaster VM disk, the NFS
server, and the Velero/Garage kopia backup layer all independently showed the exact same
empty state, going back to at least early August. This predates the disaster entirely;
it isn't something the rebuild lost.

**Operator-confirmed (2026-08-13): Gitea never had real data worth preserving.** Deployed
fresh as a normal rebuild, not a data-loss recovery.

## Storage

Single PVC (`local-path`) holding the SQLite database, repository data, and SSH host
keys once actually used.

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
