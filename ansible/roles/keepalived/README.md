# keepalived

Moves the edge virtual IP `10.0.20.5` between the two Pis with VRRP, so DNS and the
HAProxy front end stay reachable when one Pi or its resolver fails
([ADR-002](../../../docs/decisions/ADR-002-keepalived-edge-ha.md)). Runs on `rpi_nodes`.

## What it sets up

- `keepalived` from apt, enabled and started.
- `/etc/keepalived/keepalived.conf`: instance `VI_1` on `eth0`, `virtual_router_id 51`,
  `rpi-srv-01` starts as MASTER with priority 150, `rpi-srv-02` as BACKUP with 100.
- `/etc/keepalived/check_dns.sh`, run every 3 s as `chk_dns`. It fails when AdGuard
  (port 53) does not answer `NOERROR` for a local name or Unbound (port 5335) does not
  answer `NOERROR` for the root `NS`. Two failures in a row subtract 60 from the
  priority, which hands the VIP to the peer.

Any change to either file restarts keepalived.

## Deploy

```sh
cd ansible && ansible-playbook site.yml --limit rpi_nodes --tags keepalived --check --diff
cd ansible && ansible-playbook site.yml --limit rpi_nodes --tags keepalived
```

## Verify

```sh
ip -br addr show eth0                      # the VIP is listed on exactly one Pi
sudo /etc/keepalived/check_dns.sh; echo $?  # 0 on a healthy node
journalctl -u keepalived --since -1h       # state transitions
```

## Dependencies

- `keepalived_auth_pass` (Ansible Vault) for VRRP authentication.
- The health check relies on the `adguard` and `unbound` roles; the `haproxy` role binds
  the VIP.
