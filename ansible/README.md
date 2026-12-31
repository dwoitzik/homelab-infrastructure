# Ansible

Manages the base OS and services that run outside the k3s cluster.

## What Ansible manages

| Host group        | Hosts                                          | Roles (`site.yml`)                                                                                                                                                                                          |
| ----------------- | ---------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `rpi_nodes`       | rpi-srv-01 (10.0.20.2), rpi-srv-02 (10.0.20.3) | common, docker, monitoring_agent, rpi_optimize, keepalived, adguard, unbound, haproxy                                                                                                                       |
| `rpi-srv-02` only | rpi-srv-02 (10.0.20.3)                         | immich_library_mirror_target, thread_matter, home_assistant, k3s_kine_backup_target, critical_state_backup_target                                                                                           |
| `app_nodes`       | ct-srv-docker-01 (10.0.20.252)                 | common, docker, monitoring_agent                                                                                                                                                                            |
| `rybbit_nodes`    | ct-srv-rybbit-01 (10.0.20.205)                 | common, docker, monitoring_agent, rybbit                                                                                                                                                                    |
| `dmz_proxies`     | ct-dmz-proxy-01 (10.0.30.2)                    | common, docker, monitoring_agent, nginx_proxy_manager, crowdsec_bouncer                                                                                                                                     |
| `dmz_games`       | ct-dmz-games-01 (10.0.30.3)                    | common, docker, monitoring_agent, minecraft, enshrouded                                                                                                                                                     |
| `mgmt_nodes`      | pve-mgmt-01 (10.0.10.10)                       | node_exporter_native, pbs                                                                                                                                                                                   |
| `pve_hosts`       | pve-mgmt-01 (10.0.10.10)                       | pve_power, pve_host_mounts, node_exporter_native, k3s_auto_upgrade, pve_host_backup, immich_library_backup, ssd_wear_check, pve_lxc_memory_metrics, pve_zfs_health, pve_host_hardening, ansible_drift_check |
| `ai_nodes`        | ct-srv-ai-01 (10.0.20.251)                     | common, node_exporter_native, ollama                                                                                                                                                                        |
| `media_acq_nodes` | ct-srv-media-acq-01 (10.0.20.253)              | common, docker, node_exporter_native, media_acquisition                                                                                                                                                     |
| `jellyfin_nodes`  | ct-srv-jellyfin-01 (10.0.20.254)               | common, docker, node_exporter_native, jellyfin                                                                                                                                                              |
| `nfs_nodes`       | ct-srv-nfs-01 (10.0.20.100)                    | common, nfs_server                                                                                                                                                                                          |
| `atlantis_nodes`  | ct-srv-atlantis-01 (10.0.20.250)               | common, docker, node_exporter_native, atlantis, github_actions_runner                                                                                                                                       |
| `k3s_nodes`       | vm-srv-k3s-11/12/13 (10.0.20.11-13)            | common, k3s_node_tuning; vm-srv-k3s-11 also k3s_secrets_encryption, k3s_kine_backup; vm-srv-k3s-13 also critical_state_backup. k3s itself: see "k3s provisioning" below                                     |
| `all:!k3s_nodes`  | every host except the k3s nodes                | systemd_failed_units                                                                                                                                                                                        |

Every role has its own `roles/<name>/README.md` (what it deploys, how to run and verify it, restore notes).

Services that previously ran via Ansible (authelia, vaultwarden, paperless, open_webui, minio, monitoring) have been migrated to k3s and are now managed by ArgoCD.

## Disk housekeeping on Docker hosts

The `docker` role installs `docker-image-prune.timer` (Sundays 04:30, daily on the Pis):
it removes every
image that no container, running or stopped, references, plus BuildKit cache older than a
week. An image that must stay on disk without a container goes into a keep list under
`/etc/docker-image-prune/keep.d/` (`docker_image_prune_keep_dir`), written by the role
that needs it: `rpi_ha_standby` (failover images, which it also pre-pulls),
`thread_matter` (flasher, OTBR) and `atlantis` (the terraform toolbox the workflows
`docker run`). A role adding such an image must add it to its keep list; a manual
`docker image prune -a` ignores the lists and deletes those images. `common` empties the apt cache weekly
(`APT::Periodic::CleanInterval`). Run once by hand: `sudo systemctl start docker-image-prune`,
output in `journalctl -u docker-image-prune`.

## Running playbooks

Run from `ansible/`:

```bash
# Dry run (check mode)
ansible-playbook site.yml --check

# Apply to all hosts
ansible-playbook site.yml

# Apply to a single group
ansible-playbook site.yml --limit rpi_nodes

# Apply to a single host
ansible-playbook site.yml --limit rpi-srv-01
```

The vault password file must exist at `ansible/.ansible_vault_pass` before running.

## Secrets

All secrets are encrypted in `group_vars/all/vault.yml` with Ansible Vault.

```bash
ansible-vault edit group_vars/all/vault.yml
```

## k3s provisioning

`ansible/k3s-cluster/` contains the k3s installation playbook (based on k3s-ansible).
Use this to provision a fresh cluster or upgrade existing nodes.

```bash
cd ansible/k3s-cluster
ansible-playbook playbooks/site.yml -i inventory.yml
```

**Stale as of 2026-08-16 — corrected**: the cluster is single-server (`vm-srv-k3s-11`
only), not HA, and its datastore is SQLite via kine, not etcd — see
`docs/decisions/ADR-015-k3s-datastore-sqlite.md` and `docs/k3s-architecture.md` for the
full picture and why. `inventory-ha.yml` in that directory documents a 3-server/embedded-etcd
target that was tried, reverted (repeated host freezes — 3 VMs sharing one physical host/
storage pool couldn't sustain 3 concurrent etcd writers), and is **not** the current or
intended target. Do not use it for a real rebuild.

## Standalone playbooks (top-level `ansible/*.yml`)

These aren't part of `site.yml` — run them individually when needed:

| Playbook                        | Hosts                 | Purpose                                                                                                                                  |
| ------------------------------- | --------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `searxng-ai-worker-secret.yml`  | localhost             | (Re-)creates the `searxng-ai-worker` k8s Secret (URL and token of the AI answer Worker)                                                  |
| `searxng-home-secret.yml`       | localhost             | (Re-)creates the `searxng-home` k8s Secret (default place of the SearXNG info cards)                                                     |
| `vault-unseal-secret.yml`       | localhost             | (Re-)creates the `vault-unseal-keys` k8s Secret from the Ansible Vault unseal keys; run after key rotation                               |
| `tailscale.yml`                 | `rpi_nodes`           | Role `tailscale`: connects the Pis to Headscale (and removes the old MetalLB VIP DNAT workaround)                                        |
| `rpi-ha-standby.yml`            | rpi-srv-02            | Role `rpi_ha_standby`: warm-standby headscale and vaultwarden and its TLS front end (ADR-029, ADR-088)                                   |
| `litestream-standby.yml`        | rpi-srv-02            | Role `litestream_standby`: litestream replica target for the standby (ADR-029)                                                           |
| `postgres-authelia-standby.yml` | rpi-srv-02            | Role `postgres_authelia_standby`: Authelia's Postgres warm standby (ADR-030)                                                             |
| `ha-standby-dns.yml`            | `rpi_nodes`, serial 1 | Role `adguard`: points the headscale/vault hostnames at the standby (`-e adguard_ha_standby_failover=true`) or back at Traefik (ADR-088) |
