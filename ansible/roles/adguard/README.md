# adguard

AdGuard Home on both Pis: the LAN's DNS server, ad and tracker filtering, and the
split-horizon rewrites that send internal clients for `*.woitzik.dev` straight to
Traefik. Upstream is the local Unbound. Runs on `rpi_nodes`.

## What it sets up

- Docker Compose project in `/opt/adguardhome` (`adguard/adguardhome`, digest-pinned),
  host network, `mem_limit: 512m`. DNS on port 53, web UI on port 3001.
- `/opt/adguardhome/conf/AdGuardHome.yaml` from `templates/AdGuardHome.yaml.j2`. AdGuard
  rewrites its config on every save, so the role renders `AdGuardHome.yaml.desired` and
  replaces the live file (and restarts AdGuard) only when the parsed YAML differs.
- On `rpi-srv-02` only: `adguardhome-sync` in `/opt/adguardhome-sync`, which copies the
  settings from `rpi-srv-01` (origin) to `rpi-srv-02` (replica) every 15 minutes.

The config defines upstream `127.0.0.1:5335` (Unbound), DNSSEC on, the filter lists, the
UI user, and the DNS rewrites: the `*.woitzik.dev` wildcard to Traefik, more specific
answers for the raw-TCP Minecraft hostnames and `www`, and the `headscale` entry that
the failover switch below changes.

Settings changed in the web UI are overwritten on the next run when they differ from the
template. Put rewrites and rules in the template or in `adguard_user_rules`.

## Variables

| Variable                      | Default               | Purpose                                                                                          |
| ----------------------------- | --------------------- | ------------------------------------------------------------------------------------------------ |
| `adguard_user_rules`          | allowlist in defaults | Custom filtering rules (`@@` allowlist entries for SDKs apps need to start).                     |
| `adguard_ha_standby_failover` | `false`               | `true` points `headscale` and `vault` at the standby front end. Set only via the playbook below. |
| `adguard_ha_standby_frontend` | `10.0.20.3`           | Address of the standby TLS front end on `rpi-srv-02`.                                            |

## Deploy

```sh
cd ansible && ansible-playbook site.yml --limit rpi_nodes --tags adguard --check --diff
cd ansible && ansible-playbook site.yml --limit rpi_nodes --tags adguard
```

## Standby failover switch

`ansible/ha-standby-dns.yml` runs this role with `serial: 1`, so keepalived keeps the VIP
on the other Pi while AdGuard restarts, and waits for each Pi to answer again
([ADR-088](../../../docs/decisions/ADR-088-ha-standby-tls-frontend.md)):

```sh
cd ansible && ansible-playbook ha-standby-dns.yml -e adguard_ha_standby_failover=true  # to the standby
cd ansible && ansible-playbook ha-standby-dns.yml                                      # back to Traefik
```

When to use it: [failover-headscale-vaultwarden.md](../../../docs/runbooks/failover-headscale-vaultwarden.md).

## Verify

```sh
dig @127.0.0.1 photos.woitzik.dev +short    # Traefik address from the wildcard rewrite
docker logs --tail 20 adguardhome-sync      # rpi-srv-02: last sync run
```

## Dependencies

- `docker` and `unbound` roles.
- `adguard_ui_password` (Ansible Vault): UI login, also used by `adguardhome-sync`. The
  bcrypt hash uses a fixed per-host salt so the rendered config stays stable between runs.
- `keepalived` checks AdGuard on port 53 to decide which Pi holds the VIP.
