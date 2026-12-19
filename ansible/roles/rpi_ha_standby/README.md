# rpi_ha_standby

Warm standby for headscale and vaultwarden on `rpi-srv-02`
([ADR-029](../../../docs/decisions/ADR-029-warm-standby-ha-headscale-vaultwarden.md)) and
its always-on TLS front end
([ADR-088](../../../docs/decisions/ADR-088-ha-standby-tls-frontend.md)). The role lays
down config, identity files and images; it never starts the standby containers. That is
the first step of a failover, after a `litestream restore`. Runs only on `rpi-srv-02`,
from its own playbook.

## What it sets up

Standby, stopped by default, in `/opt/ha-standby`:

- `docker-compose.yml` with `headscale-standby` (loopback port 8082),
  `headscale-public-ip-record` (keeps headscale's extra DNS record at the public
  address) and `vaultwarden-standby` (loopback port 8083). Images match
  `kubernetes/apps/headscale` and `kubernetes/apps/vaultwarden`.
- `headscale/config.yaml`, `headscale/policy.hujson`, `headscale/.env` (OIDC client
  secret) and an on-host `README.md` that points at the runbook.
- Data directories under `/mnt/ssd/ha-standby/` (the restore targets) with copies of the
  primary's `noise_private.key` (headscale) and `rsa_key.pem` (vaultwarden). Without
  them a started standby mints new keys: tailnet nodes stop trusting the control server
  and vaultwarden sessions become invalid.
- Images pre-pulled, and listed in `/etc/docker-image-prune/keep.d/rpi_ha_standby.list`
  so the image prune timer keeps them.

TLS front end, always running, in `/opt/ha-standby-proxy`:

- `ha-standby-proxy` (Caddy), host network, read-only, bound to `10.0.20.3`: port 443 for
  both hostnames (LAN and tailnet clients after the AdGuard failover rewrite), port 8443
  for headscale only (internet clients via the router's failover dst-nat), plain-HTTP
  port 8081 that returns headscale-standby's `/health` (router netwatch and blackbox
  probe).
- `/usr/local/sbin/ha-standby-tls-install` with `ha-standby-tls-install.timer` (hourly,
  and 2 min after boot). It installs the certificate that the `ha-standby-tls-push`
  CronJob (`kubernetes/apps/headscale`) drops into the Litestream chroot, only if the
  chain verifies, both names match, the key matches and it does not expire before the
  installed one. It starts the proxy, or restarts it on a new certificate.
- The proxy is started by the role only once a certificate exists.

## Deploy

```sh
cd ansible && ansible-playbook rpi-ha-standby.yml --check --diff
cd ansible && ansible-playbook rpi-ha-standby.yml
```

Rerun it after a key rotation on the primary or an image bump.

## Verify

```sh
docker ps --filter name=ha-standby-proxy           # running
journalctl -u ha-standby-tls-install --since -2h   # last certificate check
sudo ls /mnt/ssd/ha-standby/headscale/data /mnt/ssd/ha-standby/vaultwarden/data
```

Between failovers the data directories hold only the two key files. Section 0 of the
runbook compares their hashes with the primary.

Alerts: `HAStandbyProxyDown`, `HAStandbyProxyDownDuringFailover`, `HAStandbyActive` and
`HAStandbyCertExpiringSoon` in `kubernetes/system/monitoring/ha-standby-alerts.yml`.

## Failover and failback

[failover-headscale-vaultwarden.md](../../../docs/runbooks/failover-headscale-vaultwarden.md).
DNS for LAN and tailnet clients is switched with `ansible/ha-standby-dns.yml` (see the
`adguard` role).

## Dependencies

- `litestream_standby` first: it creates the `litestream` user that owns the certificate
  drop directory, and the replica root this role restores from.
- `docker` role and `docker_image_prune_keep_dir` (`group_vars/all/common.yml`).
- Host firewall rules for ports 8443 and 8081 in `rpi_optimize_hostfw_extra_rules`
  (`host_vars/rpi-srv-02.yml`).
- Ansible Vault: `vault_headscale_noise_private_key`, `vault_vaultwarden_rsa_key_pem`,
  `vault_headscale_oidc_client_secret`.
