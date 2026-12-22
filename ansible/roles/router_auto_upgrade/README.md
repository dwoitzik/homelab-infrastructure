# router_auto_upgrade

Upgrades RouterOS and RouterBOOT on the MikroTik RB5009 at night, from the Proxmox host
(`pve_hosts`). The router's configuration is Terraform's (`terraform/stacks/network`);
this role only installs software.

## What a run does

`router-auto-upgrade.timer` fires at 03:05 UTC (04:05 CET, 05:05 CEST). The window sits
between CNPG's base backups (02:00 to 02:40 UTC) and Velero's R2 upload (04:00 UTC).

1. Asks the router for updates on its channel (`stable`). A new RouterOS release is only
   installed once it has been offered for 7 days (`router_auto_upgrade_min_release_age_days`).
   RouterBOOT is upgraded whenever it is behind the installed RouterOS.
2. If something is due, waits until nothing that crosses the router is running: the
   Immich snapshot, the PVE config backup, the k3s upgrade and the Oracle claim on this
   host, the Immich offsite push on rpi-srv-02, any Velero backup in progress. No upgrade
   starts after 03:30 UTC; a busy night is skipped.
3. Silences Alertmanager for 45 minutes (through the QEMU guest agent on VM 211, which
   does not need the router), writes `pre-auto-upgrade.rsc` on the router, installs
   RouterOS, waits for the reboot, checks the version and the network (DNS on AdGuard,
   internet, Traefik across VLANs), then does the same for RouterBOOT.
4. Expires the silence five minutes after the last check. A failed step sends one ntfy
   message and leaves the unit failed (`SystemdUnitFailed`); success sends nothing.

Router access is the `auto-upgrade` user (`terraform/stacks/network/auto_upgrade_user.tf`,
policies read, write, reboot, policy, test, ftp, api, rest-api, login only from 10.0.10.10; policy
makes it admin-equivalent, so the source address and the root-only env file matter), password
`vault_router_auto_upgrade_password`.

## Metrics

`/var/lib/node_exporter/textfile_collector/router_auto_upgrade.prom`:
`router_auto_upgrade_last_run_timestamp_seconds`, `router_auto_upgrade_success`,
`router_auto_upgrade_info{routeros,routerboot}`.

## Deploy

```bash
cd ansible
ansible-playbook site.yml --limit pve_hosts --tags router_auto_upgrade
```

## If an upgrade breaks the router

The router is the only path between VLANs and to the internet, so fix it from a laptop
on a LAN port with WinBox (MAC address, no IP needed):

- RouterOS: `/system package downgrade` needs the previous `routeros-*.npk` uploaded
  (download from mikrotik.com for arm64); the configuration is kept.
- Worst case Netinstall, then `network/scripts/bootstrap.rsc` and a Terraform apply of
  `terraform/stacks/network`. `pre-auto-upgrade.rsc` on the router's flash shows the
  state before the last upgrade.

Pause the upgrades with `systemctl disable --now router-auto-upgrade.timer`.
