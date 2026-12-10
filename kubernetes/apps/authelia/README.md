# Authelia

Forward-auth SSO in front of most internal services via Traefik middleware
(`Remote-User`/`Remote-Email`/`Remote-Name` headers). Users come from the file
backend, state lives in CloudNativePG Postgres (`kubernetes/system/postgres/cluster.yml`),
sessions in Redis.

## Storage / secrets

- Users: file backend (`authentication_backend.file`), not Postgres.
  `users_database.yml` is mounted read-only from the `authelia-users-db` Secret, which
  `users_database_secret.yml` syncs from Vault (`secret/authelia`,
  `users-database-yml`). Adding a user or changing a password means updating that Vault
  value; nothing in the database holds accounts.
- Postgres: authentication logs, OAuth2/OIDC sessions, WebAuthn/TOTP registrations
  and other runtime state.
- `storage-key`: the actual data-encryption key for secrets Authelia stores encrypted at
  rest (TOTP secrets, WebAuthn credentials). This is the one value that must survive a
  restore intact — if it's lost, existing 2FA registrations become unusable even if the
  database itself is fine. It lives in Vault at `secret/authelia`/`storage-key`,
  deliberately *not* in the routine `external-secret.yml` field list (rotation safety) —
  pull it via a one-off ExternalSecret pointed at that specific property if it's ever
  missing from the live `authelia-secrets` Secret.
- `storage-password`: the Postgres role's own login password — separate from
  `storage-key`, regenerable via `ALTER USER authelia WITH PASSWORD ...` without any data
  loss, unlike `storage-key`.
- Redis (`kubernetes/system/redis/redis.yml`) runs with `--appendonly yes` on an
  `nfs-client` PVC, so sessions survive a Redis restart. Losing the volume only logs
  everyone out; no account or 2FA data lives there.

## How to restore

Restore the Postgres PVC (CNPG: hibernate via `cnpg.io/hibernation: "on"`, swap the PVC
contents, un-hibernate — never `spec.instances: 0`, CNPG rejects that). Then confirm
`storage-key` in the live Secret matches Vault's copy before declaring it done — a
schema-intact database with the wrong `storage-key` will start and look healthy while
silently being unable to decrypt existing 2FA secrets.

## Known gotchas

- CNPG's Postgres image needs a broad `host all all <pod-cidr> scram-sha-256` line in
  `pg_hba.conf` for pod-to-pod connections — the default template only covers
  loopback/local. If a *fresh* (not restored) instance can't authenticate from another
  pod, check this first.
- OTP notifications use the `filesystem` notifier, not SMTP — codes land in
  `/tmp/notification.txt` inside the pod, not an inbox.
