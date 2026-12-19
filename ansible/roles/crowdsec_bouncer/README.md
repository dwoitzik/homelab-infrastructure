# crowdsec_bouncer

CrowdSec firewall bouncer (nftables) on the DMZ proxy host. It pulls decisions
from the CrowdSec agent that `nginx_proxy_manager` runs next to NPM and blocks
those IPs in nftables.

## Hosts

`dmz_proxies` (ct-dmz-proxy-01), after `nginx_proxy_manager` in the same play.

```sh
cd ansible && ansible-playbook site.yml --limit dmz_proxies --tags crowdsec_bouncer --check --diff  # dry run first
cd ansible && ansible-playbook site.yml --limit dmz_proxies --tags crowdsec_bouncer
```

## What it sets

- Installs `crowdsec-firewall-bouncer-nftables` from apt; the role does not add a
  package repository.
- In `/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml`: `api_key` from Vault,
  `api_url: http://127.0.0.1:8080/` (the `crowdsec` container's LAPI port,
  published on localhost only), `mode: nftables`. Each change restarts
  `crowdsec-firewall-bouncer`.
- Enables and starts `crowdsec-firewall-bouncer`.

## Dependencies

- `nginx_proxy_manager` with `npm_enable_crowdsec: true` (set in
  `group_vars/dmz_proxies.yml`), which provides the LAPI on `127.0.0.1:8080`.
- Vault: `vault_crowdsec_api_key`, a bouncer key registered in that LAPI.

## Verify

```sh
systemctl status crowdsec-firewall-bouncer
docker exec crowdsec cscli bouncers list   # bouncer shows a recent last pull
nft list tables
```
