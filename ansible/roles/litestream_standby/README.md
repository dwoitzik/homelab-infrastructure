# litestream_standby

Receiving end of the Litestream replication for headscale and vaultwarden on
`rpi-srv-02` ([ADR-029](../../../docs/decisions/ADR-029-warm-standby-ha-headscale-vaultwarden.md)).
The Litestream sidecars in `kubernetes/apps/headscale` and `kubernetes/apps/vaultwarden`
push their SQLite WAL here over SFTP; the `litestream` binary is installed for the
`litestream restore` step of a failover. Runs only on `rpi-srv-02` (it has the USB SSD),
from its own playbook.

## What it sets up

- System user `litestream` with `nologin` shell and one authorized key
  (`litestream_standby_public_key`, public half only).
- `/etc/ssh/sshd_config.d/litestream.conf`: `Match User litestream` with
  `ChrootDirectory` on the replica root, `ForceCommand internal-sftp`, key auth only, no
  forwarding. Validated with `sshd -t` before sshd reloads.
- Replica root `/mnt/ssd/litestream-replicas` (root-owned, required by the chroot) with
  one `0700` directory per app in `litestream_standby_apps` (`headscale`, `vaultwarden`).
- The pinned arm64 `litestream` .deb (`litestream_standby_version`, checksum-verified),
  downloaded only when that version is not installed.

## Deploy

```sh
cd ansible && ansible-playbook litestream-standby.yml --check --diff
cd ansible && ansible-playbook litestream-standby.yml
```

Run it before `rpi-ha-standby.yml`: that role writes the certificate drop directory as
the `litestream` user created here.

## Verify

```sh
sudo ls -la /mnt/ssd/litestream-replicas/headscale /mnt/ssd/litestream-replicas/vaultwarden
litestream version
```

Recent files under each app directory mean the sidecars are replicating.

## Restore

The replicas are the input of the failover:
[failover-headscale-vaultwarden.md](../../../docs/runbooks/failover-headscale-vaultwarden.md)
(step 3 restores them with `litestream restore` into the standby data directories that
`rpi_ha_standby` creates).

## Dependencies

- The SSD mounted at `/mnt/ssd` (`rpi_optimize_ssd_mount` in `host_vars/rpi-srv-02.yml`).
- The private key lives only in the cluster, as the Secret the sidecars use.
- `rpi_ha_standby` reads from the same replica root (`rpi_ha_standby_litestream_replica_root`
  must match `litestream_standby_replica_root`).
