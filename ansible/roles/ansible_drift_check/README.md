# ansible_drift_check

Weekly check-mode run of every playbook against every host, from the Proxmox host
(ADR-084). The management VLAN is the only place with an SSH path into every VLAN.
Report only: nothing is applied. Runs on `pve_hosts`.

## What it sets up

- `/opt/ansible-drift-check/venv`: ansible-core pinned to
  `ansible_drift_check_ansible_core_version` (must match the ansible-core that applies
  changes, otherwise some modules render files differently and show as drift), plus
  `passlib` and `bcrypt<4.1` for the `adguard` role's `password_hash`.
- `/etc/ansible-drift-check/` (`0700`): `vault-pass` (copied from the controller's
  `ansible/.ansible_vault_pass`) and `ntfy-topic` (`vault_ntfy_topic`), both `0600`.
- A dedicated key, `/root/.ssh/ansible_drift_check_ed25519`, authorized for
  `ansible_user` on every inventory host with
  `from="{{ ansible_drift_check_source_addresses }}"`.
- `/usr/local/sbin/ansible-drift-check.sh`, `ansible-drift-check.service` (oneshot,
  `TimeoutStartSec=3h`) and `ansible-drift-check.timer` (Sundays 06:30, up to
  15 minutes random delay, `Persistent=true`).

Each run:

1. Clones the repo to `/opt/ansible-drift-check/repo` on first run, then resets it to
   `origin/main` and installs `requirements.yml` collections.
2. Runs `site.yml --check --diff --limit <host>` once per inventory host (30 minute
   timeout each), then each playbook in `ansible_drift_check_extra_playbooks` once.
3. Writes `ansible_drift_check.prom` to the textfile collector:
   `ansible_drift_check_success`, `ansible_drift_check_last_run_timestamp_seconds`,
   `ansible_drift_check_drifted_targets`, `ansible_drift_check_error_targets`.
4. Sends one ntfy message listing hosts with changes (and the changed task names),
   failures or unreachable hosts. A clean run sends nothing. If more than half the
   targets fail, the run is treated as broken: success is set to 0 and no ntfy is
   sent; `AnsibleDriftCheckStale` reports it instead.

Logs: `/opt/ansible-drift-check/logs/<timestamp>/<target>.log`, kept 56 days.

## Key variables

| Variable                                   | Default                                                                                          |
| ------------------------------------------ | ------------------------------------------------------------------------------------------------ |
| `ansible_drift_check_schedule`             | `Sun *-*-* 06:30:00`                                                                             |
| `ansible_drift_check_ansible_core_version` | `2.16.3`                                                                                         |
| `ansible_drift_check_source_addresses`     | `10.0.10.10,10.0.20.1`                                                                           |
| `ansible_drift_check_extra_playbooks`      | `rpi-ha-standby.yml`, `litestream-standby.yml`, `postgres-authelia-standby.yml`, `tailscale.yml` |
| `ansible_drift_check_textfile_dir`         | `/var/lib/node_exporter/textfile_collector`                                                      |

The `k3s-cluster/` playbooks and `vault-unseal-secret.yml` are not checked.

## Deploy

The authorize task is delegated to every inventory host, so a run needs all of them
reachable.

```sh
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags ansible_drift_check --check
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags ansible_drift_check
```

Add a new standalone playbook to `ansible_drift_check_extra_playbooks`; a new host in
`inventory.ini` is picked up automatically, but needs the key, so rerun the role.

## Verify

```sh
systemctl start ansible-drift-check.service   # takes a while
journalctl -u ansible-drift-check.service
cat /var/lib/node_exporter/textfile_collector/ansible_drift_check.prom
```

`AnsibleDriftCheckStale` (`kubernetes/system/monitoring/silent-failure-alerts.yml`)
fires when the check has not completed for 8 days or the last run failed.

## Dependencies

- Vault: `vault_ntfy_topic`; the vault password file on the controller.
- Firewall rules `fwd_09h_pve_ansible_srv` and `fwd_09i_pve_ansible_dmz` open tcp/22
  from the Proxmox host to the SRV and DMZ VLANs (ADR-084).
