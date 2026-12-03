# Architecture Decision Records

Every non-obvious infrastructure decision in this repo, in one place. See
`ADR-000-template.md` for the format. Numbers below aren't fully
sequential — 030 and 034 are reserved for decisions in review, not
skipped by accident.

| ADR | Decision | Status |
|---|---|---|
| [001](ADR-001-unbound-recursive-dns.md) | Unbound as recursive DNS resolver | Accepted |
| [002](ADR-002-keepalived-edge-ha.md) | Keepalived for edge node high availability | Accepted |
| [003](ADR-003-garage-terraform-backend.md) | Garage as self-hosted Terraform state backend | Accepted |
| [004](ADR-004-backup-strategy.md) | 3-2-1 backup strategy with PBS and rclone | Accepted |
| [005](ADR-005-nfs-over-longhorn.md) | NFS storage instead of Longhorn | Accepted |
| [006](ADR-006-cloudnativepg-authelia.md) | CloudNativePG for Authelia's Postgres backend | Accepted |
| [007](ADR-007-velero-kopia-pvc-backup.md) | Velero + Kopia for PVC-level backup | Accepted |
| [008](ADR-008-networkpolicy-default-deny.md) | Default-deny NetworkPolicies for apps and monitoring namespaces | Accepted |
| [009](ADR-009-vault-auto-unseal.md) | Vault auto-unseal via polling sidecar | Accepted |
| [010](ADR-010-media-acquisition-lxc.md) | Dedicated LXC for the media acquisition stack, VPN-wrapped at the network level | Accepted |
| [011](ADR-011-cloudflare-tunnel-external-access.md) | Cloudflare Tunnel for external service exposure (Immich) | Accepted |
| [012](ADR-012-atlantis-lxc-migration.md) | Move Atlantis out of k3s onto its own LXC | Accepted |
| [013](ADR-013-tor-proxy-indexer-queries.md) | Tor SOCKS5 proxy for indexer queries, fail-closed | Accepted |
| [014](ADR-014-etcd-topology.md) | etcd topology — restore single-server, or commit to real 3-node HA | Proposed |
| [015](ADR-015-k3s-datastore-sqlite.md) | k3s datastore — SQLite, not etcd | Accepted |
| [016](ADR-016-storage-class-policy.md) | Storage class policy — NFS-client default + local-path for embedded DBs | Accepted |
| [017](ADR-017-rpi-role.md) | Raspberry Pi role — DNS/edge only, not a k3s cluster member | Accepted |
| [018](ADR-018-kubernetes-distribution.md) | Kubernetes distribution — stay on k3s | Accepted |
| [019](ADR-019-k3s-vm-disk-placement.md) | k3s VM disk placement stays on NVMe thin-pool, not HDD | Accepted |
| [020](ADR-020-grafana-dashboard-curation-scope.md) | Grafana dashboard curation scope | Accepted |
| [021](ADR-021-atlantis-off-public-internet.md) | Replace Atlantis's public webhook with a self-hosted GitHub Actions runner | Accepted |
| [022](ADR-022-headscale-off-cluster-to-rpi.md) | Move Headscale off the k3s cluster to rpi-srv-02 | Accepted (decision only — see Consequences) |
| [023](ADR-023-shared-disk-bulk-io-guard.md) | Guard bulk background I/O jobs against the single shared NVMe | Accepted |
| [024](ADR-024-garage-meta-lmdb-dedicated-disk.md) | Garage metadata to LMDB on a dedicated disk, off local-path | Accepted |
| [025](ADR-025-vault-approle-for-recovery-agent.md) | Narrow Vault AppRole for the recovery agent, root token out of the working path | Accepted |
| [026](ADR-026-three-vm-topology-overhead.md) | Keep the 3-VM-on-one-host k3s topology | Accepted |
| [027](ADR-027-declared-vs-live-drift-guard.md) | Declared-vs-live drift guard for non-ArgoCD-managed manifests | Accepted |
| [028](ADR-028-mechanical-secret-exposure-prevention.md) | Make secret exposure mechanically impossible, not just against the rules | Accepted |
| [029](ADR-029-warm-standby-ha-headscale-vaultwarden.md) | Warm-standby HA for Headscale + Vaultwarden on rpi-srv-02 | Replication live and restore-tested; standby not usable yet |
| [031](ADR-031-jellyfin-stays-lxc-not-k8s.md) | Jellyfin stays on a dedicated LXC, not migrated into k3s | Accepted |
| [032](ADR-032-claude-agent-dedicated-tunnel.md) | claude.woitzik.dev gets its own Cloudflare Tunnel, not a firewall hole | Superseded 2026-08-27 |
| [033](ADR-033-public-exposure-allowlist.md) | Public exposure is an explicit allowlist of two hostnames, not a wildcard | Accepted |
| [035](ADR-035-scanopy-topology-mapping.md) | Scanopy for network topology mapping | Accepted (MGMT/DMZ daemons retired) |
| [041](ADR-041-searxng-egress-fingerprint-blocking.md) | SearXNG general-web engines blocked by request-fingerprint detection | Accepted |
| [054](ADR-054-media-acq-gitops-converge.md) | Media-acq stack converges to git main with automatic broken-release rollback | Accepted |
| [055](ADR-055-lan-minecraft-dmz-access.md) | Minecraft reachability for LAN players through the DMZ stream proxy | Accepted, applied |
| [056](ADR-056-pve-watchdog-load-bar-and-io-wait.md) | pve watchdog load bar tracks I/O-wait; safety alerts restored | Accepted, applied |
| [057](ADR-057-pause-in-cluster-trivy-scanning.md) | In-cluster Trivy Operator paused; PR CI owns the vulnerability gate | Accepted, applied |
| [058](ADR-058-pve-watchdog-snapshot-and-nvme-errors.md) | pve watchdog also flags stale snapshots and NVMe resets/timeouts | Accepted, applied |
| [059](ADR-059-headscale-public-dns-cloudflare-ddns.md) | headscale's public name resolves via a Cloudflare A record, not the MikroTik DDNS CNAME | Accepted, applied |
| [062](ADR-062-offsite-r2-3-day-retention.md) | Offsite R2 backup retains 3 days, not 7 | Accepted, applied |
| [063](ADR-063-renovate-digest-minimum-release-age.md) | Renovate digest/pin updates bypass minimumReleaseAge at branch stage | Accepted, applied |
| [064](ADR-064-jellyfin-public-exposure.md) | Jellyfin is promoted to the public allowlist via the Cloudflare Tunnel | Accepted (apply pending) |
| [065](ADR-065-enshrouded-dedicated-server.md) | Enshrouded dedicated server on the DMZ game LXC (Wine) | Accepted, applied |
| [066](ADR-066-tmpfs-for-sab-incomplete-downloads.md) | SABnzbd incomplete downloads on a host tmpfs | Superseded by 073 |
| [067](ADR-067-velero-fs-backup-fail-fast-timeout.md) | Velero fails fast on a stuck volume upload (45m pod volume and item operation timeouts) | Accepted |
| [068](ADR-068-4k-hdr-transcode-not-hardware-accelerated.md) | Jellyfin HDR tone-mapping is not hardware-accelerated on the host APU; HDR plays via Direct Play | Accepted, applied |
| [069](ADR-069-enshrouded-1-0-linux-depot-removed.md) | Enshrouded 1.0 removed the Linux depot; Windows depot, Steamworks client path, buildid-checked updates every 15 minutes | Accepted, applied |
| [070](ADR-070-paperless-beat-schedule-off-nfs.md) | The paperless beat schedule database moves off NFS via a symlink into a node-local volume | Accepted, applied |
| [071](ADR-071-ansible-role-images-digest-pinned.md) | Every container image in the Ansible roles is pinned to a digest | Accepted, applied |
| [072](ADR-072-unattended-upgrades-third-party-origins.md) | unattended-upgrades covers the third-party repositories (Raspberry Pi, Docker, Tailscale) | Accepted, applied |
| [073](ADR-073-sab-incomplete-on-hdd-4k-without-remux.md) | SABnzbd scratch back on the archive HDD; 4K HDR releases without Remux | Accepted, applied |
| [074](ADR-074-rybbit-public-path-through-traefik.md) | Rybbit's public path goes through Traefik; only the tracker endpoints are open, the dashboard sits behind Authelia | Accepted |
| [075](ADR-075-offsite-backup-logical-db-dumps.md) | Offsite backup carries pg_dump archives, not raw database directories or emptyDirs | Accepted |
| [076](ADR-076-subnet-router-host-network.md) | The tailnet subnet router runs on the host network with a fixed port, so off-LAN peers can connect directly | Superseded the same day (reverted, see the ADR); direct paths to rpi-srv-02 verified 2026-11-25 |
| [078](ADR-078-argocd-manages-its-own-workloads.md) | ArgoCD manages its own workloads from the upstream manifest plus resource requests, without prune | Accepted, applied |
| [079](ADR-079-traefik-crowdsec-plugin-local.md) | Traefik loads the CrowdSec plugin from a local image, and a startup probe keeps a pod without it out of service | Accepted, applied |
| [080](ADR-080-k3s-upgrade-by-binary-swap.md) | k3s upgrades swap the binary one minor at a time and drain only pods that can move | Accepted, applied |
| [081](ADR-081-cnpg-barman-cloud-plugin.md) | CNPG backups run through the Barman Cloud plugin, on the same bucket paths as the in-tree method | Accepted, applied |
| [082](ADR-082-nightly-k3s-auto-upgrade.md) | Nightly k3s upgrades from the Proxmox host, with snapshot rollback | Accepted |
| [083](ADR-083-node-pinned-pod-priority.md) | Pods pinned to a node by a local-path volume or a DaemonSet outrank movable pods | Accepted, applied |
| [084](ADR-084-scheduled-ansible-drift-check.md) | Weekly Ansible check-mode drift report from the Proxmox host | Accepted, applied |
| [085](ADR-085-slo-burn-rate-windows.md) | SLO burn-rate alerts on the SRE Workbook windows, `for:` against low probe volume | Accepted, applied |
| [086](ADR-086-router-brute-force-protection.md) | Router brute-force protection matches what is exposed: MAC access off the WAN port, a flood guard on WAN 443 | Accepted, applied |
| [087](ADR-087-traefik-v3.md) | Traefik v2.11 to v3 in two chart steps (28.3.0, then 42.x) | Accepted, applied |
| [088](ADR-088-ha-standby-tls-frontend.md) | TLS front end on rpi-srv-02 for the headscale/vaultwarden standby: cluster-issued cert pushed over the Litestream SFTP account, AdGuard switch by playbook, router netwatch for the public path | Accepted, applied |
| [089](ADR-089-monitoring-state-on-archive-hdd.md) | Prometheus, Loki and Uptime Kuma state on the archive HDD (NFS export, static PVs; Kuma on a zvol) to cut boot-NVMe wear | Accepted, applied |
| [090](ADR-090-thread-border-router-on-rpi-srv-02.md) | Thread border router and Matter server on rpi-srv-02, commissioning over the Pi's Bluetooth, OTBR gated on a flashed radio | Accepted, partly applied |
| [091](ADR-091-oracle-cloud-always-free-offsite.md) | Oracle Cloud Always Free as offsite: admin-only bootstrap stack, compartment quota at the free allowance, tailnet-only VM, restic-encrypted photo copy | Accepted, applied |

## In review, not yet in this table

- **ADR-030** — Physical streaming-replication warm standby for Authelia's
  Postgres. Code-complete, unapplied, pending review of a new
  externally-reachable database endpoint before it's load-bearing.
- **ADR-034** — Proxmox host power and reliability tuning (CPU governor,
  ZFS tuning, backup throttling/health-check, watchdog backoff, RAPL
  metrics, swappiness).
