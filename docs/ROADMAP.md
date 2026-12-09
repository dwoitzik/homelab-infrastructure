# Homelab Roadmap

Last full review: 2026-11-05; status updated 2026-11-25 (security, stability, performance/storage wear, network).
The previous roadmap, written around the August rebuild, is kept unchanged in
[`docs/archive/ROADMAP-2026-08.md`](archive/ROADMAP-2026-08.md).

This file lists goals and work packages. Detailed findings with evidence for open
security items are tracked outside the public repository and land here once fixed.

## Operating principles

Every item below is done so it stays done without someone remembering it:

- **Updates are automatic.** Renovate covers container images, GitHub Actions,
  Terraform providers, pre-commit hooks and, since November 2026, the Helm charts
  referenced from ArgoCD Applications. Patch releases auto-merge after a three-day soak
  once every CI check passes, including a job that renders each chart with this repo's
  values against the cluster's Kubernetes version. Minor and major releases arrive as PRs.
- **Drift is detected, not discovered.** GitOps for the cluster (nothing hand-applied),
  Terraform through the PR-comment workflow, Ansible with a scheduled drift report.
- **Every failure mode that bit once gets an alert.** A fix is not finished until the
  same failure would page.
- **Changes are verified against live state**, not against a green pipeline or a
  "Synced" label.

## Done in this review

| Area     | Change                                                                                                                                                                            |
| -------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| TLS      | Wildcard renewal unblocked (cert-manager v1.14 → v1.19.6, DNS-01 egress); renewal-overdue alert; weekly report reads origin certificate expiry                                    |
| Secrets  | External Secrets Operator reconnected to Vault after a hand-applied NetworkPolicy cut it off; sync-failure alert; ESO metrics scraped for the first time                          |
| Policy   | Kyverno policies moved under GitOps, extended to init containers and the `security` namespace; drift CronJob for running pods                                                     |
| CI       | Terraform plan/apply workflows restricted to the repository owner and to same-repo branches                                                                                       |
| Backups  | Immich photo library mirrored nightly to the archive pool with 30 days of ZFS snapshots and a staleness alert                                                                     |
| Services | OnlyOffice removed (unused); Enshrouded server checks Steam for new builds every 15 minutes                                                                                       |
| Alerting | Drive-wear warnings reach Discord; RESOLVED notifications delivered (group interval no longer outlives Alertmanager's resolved-alert GC); failed and missing PBS backup runs page |

## Now (November 2026)

### Storage wear: replace the host NVMe before it reaches 90 %

The Proxmox boot/VM drive is at 80 % rated wear and writes about 135 GB/day. At that
rate it reaches 90 % around the end of December.

- [ ] Order a replacement: ≥1 TB, DRAM, TLC, ideally with power-loss protection
      (fsync-heavy workload: kine, Postgres, LMDB). Swap in a December window.
- [ ] Cut write volume (estimates in GB/day saved):
  - [x] vzdump falls back to suspend mode for one container and staged ~19 GB on the
        host root every other night: staging moved to an ACL-capable dataset on the
        archive pool (~9)
  - [x] Datastore churn: provisioner lease removed, Kyverno lease retry 2s → 10s,
        ArgoCD reconcile 5 → 15 min, Velero BSL validation hourly (~8–10). The CNPG
        operator lease stays at 2s: no retry flag, and disabling leader election would
        let two operators overlap during a rolling update
  - [x] CNPG `archive_timeout` 5 → 30 min (~5–8). Found on the way: the postgres
        Application ignored every Cluster spec, so no Cluster change had ever deployed;
        it now uses server-side diff/apply
  - [x] Garage metadata snapshots every 6 h; Loki chunk sizing (~3–5)
  - [x] Prometheus: drop duplicate kubelet-scraped apiserver series (~2–3)
  - [x] Remove Chaos Mesh (no experiments; daily re-rollout from a random chart annotation)
  - [x] VM filesystems `noatime,commit=60` + periodic fstrim; weekly `pct fstrim`
- [x] Correct `docs/HARDWARE.md`: `nfs-client` volumes live on the NVMe, not the HDD.

### Backups that would actually restore

- [ ] Immich library offsite copy (R2, ~74 GiB, about $1/month): owner decision
- [x] Base backups for every CNPG cluster (Authelia's schedule also ran hourly instead of daily: CNPG cron has a seconds field)
- [x] Consistent database backups: `pg_dump` pre-hooks instead of file copies of live data directories
- [x] Vault backed up as a consistent raft snapshot instead of a raw copy of its data directory
- [x] PBS: daily schedule and weekly verify job; GC failures, verify failures and stale
      verify runs page (GC had been failing since 2026-11-22 on a cache inside the datastore)
- [ ] PBS offsite sync of the datastore (~238 GiB, about $3.40/month on R2): owner decision
- [x] kine datastore copied off-host every 6 h (`VACUUM INTO`, integrity-checked, rpi-srv-02 SSD), restore tested
- [x] Monthly restore test extended from Vault to a Postgres database (CNPG recovery into a scratch cluster); Vault half fixed to check the raft snapshot

### Security hygiene

- [ ] Finish retiring the Atlantis deployment that GitHub Actions replaced (ADR-021),
      including its credentials. Server, config, dead GitHub token and webhook secret
      removed (ADR-021 "Retirement"); left: list HashiCorp Vault KV paths and remove any
      Atlantis-only entry
- [x] Remove unused cluster tooling with broad permissions
- [x] Hypervisor patch management and account hardening under Ansible
- [x] One ingress path for every public service, so all requests pass the same rate
      limiting and CrowdSec bouncer
- [x] Every NetworkPolicy under GitOps; default-deny ingress in every namespace
- [x] Pod Security `baseline` enforced in application namespaces (`apps`,
      `changedetection`); host-level agents live in `host-agents`
- [x] Encryption at rest for cluster secrets; key material kept apart from data backups
      (ADR-077)
- [x] Merged Terraform changes planned and applied promptly

### Headscale / remote access

- [x] Keep Headscale current
- [x] ~~Exit-node route advertisements match what each node can actually serve
      (ADR-043)~~ Won't do: no IPv6 in use; exit node intentionally unused.
- [x] Direct peer connections for the subnet router instead of relayed traffic. Host side
      done (ADR-076: endpoint-independent NAT, fixed port 41641); still to prove with an
      off-LAN client, plus a UDP 41641 forward (FritzBox and MikroTik) for carriers with
      a hard NAT
- [x] Control-plane DNS served by Cloudflare (ADR-059)
- [x] Make the documented standby (ADR-029) real, or remove it from the docs: docs now
      describe an off-host replica, not a standby (ADR-029, 2026-11-12 status)
- [x] Finish the headscale/vaultwarden standby: identity keys and OIDC secret on
      `rpi-srv-02`, images kept in step with the primary, failover rehearsed (2026-11-27)
- [x] TLS endpoint for `headscale.woitzik.dev`/`vault.woitzik.dev` on `rpi-srv-02`, so the
      standby can serve with `pve-mgmt-01` down: Caddy with a cluster-pushed certificate,
      router netwatch for the public path, playbook DNS switch; rehearsed 2026-11-27 (ADR-088)

### DNS

- [x] DNSSEC validation in Unbound
- [x] Health-checked keepalived failover for the DNS VIP

## Next (December 2026 – January 2027)

### Platform upgrades, one step at a time

- [x] k3s to a supported minor (1.31 to 1.34), one minor per step with a snapshot before
      each; the binary-swap procedure is in `docs/runbooks/k3s-upgrade.md` (ADR-080)
- [x] Platform components to current releases: Vault 2.2.2, ArgoCD 3.6.3, CloudNativePG
      1.30.2 with PostgreSQL 17.12, Kyverno 1.19, MetalLB 0.16.2, kube-prometheus-stack 93
- [x] Remaining platform majors: External Secrets 2.15 (manifests on v1, Vault login via
      Kubernetes auth instead of a stored root token), Traefik v3.7 (ADR-087), Velero 1.18,
      Kyverno 1.20 with ValidatingPolicy
- [ ] Second disk for the `archive` pool: a single USB disk without redundancy or SMART
      holds the PBS datastore, Garage and media; ZFS integrity alerts exist since 2026-11-26
- [x] Move log shipping from the deprecated Promtail chart to Grafana Alloy
- [ ] Tempo 2.9 to 3.x: grafana/helm-charts deprecated the `tempo` chart at 1.24.4 (Tempo
      2.9.0) and it now lives in grafana-community/helm-charts, where 2.x and 3.x are
      majors. Tempo 2.9 gets security fixes only until 2026-12-31. Read the "Migrate to
      Tempo 3.0" guide first; nothing sends traces yet, so dropping the local trace data
      is acceptable if the block format does not carry over
- [ ] Loki chart majors from grafana-community/helm-charts (7.x up to 21.x, Loki 3.7);
      grafana/helm-charts' own `loki` 7.x is the Enterprise Logs chart, not a successor
- [x] Application majors (Jellyfin, Immich, Headscale) kept current by Renovate (Renovate
      auto-merge was stalled since 2026-11-15 by a wrong git author; Immich server and ML
      kept in lockstep by CI). Jellyfin 12 waits for an SSO plugin build

### Reliability

- [x] Real Postgres standby for Authelia on the Raspberry Pi (ADR-030, streaming since 2026-11-23)
- [x] Alertmanager `Watchdog` drives the dead man's switch instead of a CronJob
- [x] Stale failed Jobs cleaned up automatically so `KubeJobFailed` means something
- [x] Nextcloud and Firefly III background jobs: re-enable or decommission the apps
- [x] Resource requests on every pod (k3s-bundled local-path-provisioner excepted); requests
      fit after losing a worker, checked by `KubeMemoryOvercommitWorkerLoss`
- [x] Scheduled Ansible drift report: weekly check-mode run from the Proxmox host, ntfy only
      on drift (ADR-084). Applying stays manual.
- [x] cloudflared: two replicas, metrics and an alert on tunnel connections
- [x] MetalLB pool and DHCP ranges separated from static addresses
- [ ] Drill the external-secrets alerts: `ExternalSecretNotSyncing` and its `absent()` partner
      `ExternalSecretsMetricsMissing` (`silent-failure-alerts.yml`) have never been seen to
      fire. Break the `vault` ClusterSecretStore auth on purpose (for example point it at a
      non-existent Kubernetes auth role), confirm the critical alert reaches ntfy after its
      30 minutes, restore, confirm it resolves. Then scale the controller to zero for the
      `absent()` alert. Record the result in the LEDGER. Raised by a reader of the Vault
      goroutine-leak post (2026-12-03).
- [ ] Decide control-plane isolation for `vm-srv-k3s-11`. The `NoSchedule` taint set after the
      2026-06-18 load-90 incident (archive ROADMAP-2026-08) is gone: by 2026-09-09 all three nodes
      had zero taints (commit 1027b7df), and on 2026-12-03 k3s-11 ran 25 `apps` pods plus velero,
      monitoring, argocd and database pods. No ADR or LEDGER entry records the removal. Either
      re-taint and move the apps off (check the PVCs pinned to k3s-11 first, e.g. vaultwarden
      dd96b9c4), or write an ADR that accepts a schedulable server node and add the
      load/eviction alerts that make that safe.

### Raspberry Pi SSD

- [x] Boot rpi-srv-02 from its SSD instead of the SD card (SD card stays as boot fallback,
      `docs/runbooks/rpi-srv-02-ssd-boot.md`)
- [ ] Use it as a second, physically separate backup target for small critical state
      (Vault, Vaultwarden, Headscale, kine, database dumps)
- [ ] Evaluate running Prometheus there to take ~8 GB/day off the host NVMe and keep
      alerting alive during a host outage

### Network

- [x] QoS with a CAKE queue tree on the WAN interface
- [x] Router input chain scoped per source to the ports each one needs: IN-05 (API ports
      8728/8729 for the whole SRV VLAN) removed, its only client was an unmanaged
      MikroDash container that could not log in (#1345)
- [x] Router brute-force protection reworked (ADR-086): MAC WinBox/Telnet limited to
      admin interfaces, connection-flood list for WAN 443
- [x] Remove stale firewall rules (7 rules with zero hits removed)

### Corrections found by the blog audit (2026-11-25)

A technical audit of every woitzik.dev post checked its claims against this repo.
These are the places where the repo itself is wrong or internally inconsistent; the
posts already say the correct thing.

- [x] `kubernetes/apps/garage/garage.yml` sets `GARAGE_CONFIG`, which Garage ignores
      (it reads `GARAGE_CONFIG_FILE`). It only works because `/etc/garage.toml` is the
      default path. Rename the variable or drop it.
- [x] ADR-046: port 8200 is `0x2008`, not `0x2014`; the `/proc/net/tcp` check looked
      for port 8212 and proves nothing. A timeout instead of a refusal means the
      listener still existed but was not serving, so the "nothing was listening"
      reasoning needs rewriting.
- [x] Alert on LXC memory-cgroup pressure (`memory.events` `high` rate or
      `memory.pressure`). The tmpfs stall in ADR-066 showed up only as host load;
      ~8 million `memory.high` events had accumulated before anything paged.
- [x] ADR-066: tmpfs pages cannot stay resident "well past" the 4 GB limit; the excess
      was reclaimed and swapped. Reword.
- [x] ADR-069: "24 deleted files" (SteamCMD log) and "the executable and 32 `.dat`
      containers were missing" contradict each other. Settle the count.
- [x] ADR-045: the access log shows `wiso+steuer`, the direct test `wiso steuerung`,
      both described as "the same queries".
- [x] ADR-040: `auth.woitzik.dev` has no public A record; inside the LAN and the
      cluster it resolves to the Traefik VIP through the AdGuard rewrite. Fix the wording.
- [x] `ansible/roles/monitoring_agent/templates/promtail.yml.j2` labels `container`
      from `attrs.name`, but `daemon.json` sets no `labels`/`env`/`tag` log-opts, so
      `attrs` is empty and the label is never set. Use Docker service discovery
      (`__meta_docker_container_name`) or retire the template if Alloy has replaced it.

- [ ] `renovate.json`: the `timestamp-optional` rule for updates without a release
      timestamp matches `["digest", "pin"]` only. Check whether `pinDigest` updates for
      GitHub Actions (from `helpers:pinGitHubActionDigests`) can sit on a pending
      `renovate/stability-days` check the same way (renovatebot/renovate#45236 names
      `pinDigest` explicitly) and add it to the rule if so.

### Found by the YouTube fact-check (2026-12-09)

Read-only checks while scripting the Woitzik Labs videos. Not fixed from there; listed here
so they get fixed in this repo.

- [ ] `mc.woitzik.dev` fails from outside because the playit relay routes by the hostname
      in the Minecraft handshake. Status pings on 2026-12-09: with `doing-sigma.gl.joinmc.link`
      in the handshake the relay answers `Paper 26.3` on 25565 and 35252; with `mc.woitzik.dev`
      it resets the connection on both. With our SRV record the client's server-list ping sends
      the typed host and the join sends the SRV target (Mojang MC-278651), so the list likely
      shows the server offline while joining likely works; untested with a real client. The
      SRV port now mirrors playit's own record (35252, #1518), which changes nothing for
      players. Options: register `mc.woitzik.dev` with playit as an external domain (premium,
      NS delegation of the subdomain), or give players `doing-sigma.gl.joinmc.link`. ADR-055's
      path for the IPv6 setting is outdated: it is now per agent (Agents, agent, "Allow IPv6"),
      and it is off.
- [ ] Probe `mc.woitzik.dev` from outside. STEADY-STATE.md says it is not probed, so this
      outage paged nobody. Use a server-list ping with `mc.woitzik.dev` in the handshake (TCP
      connect plus status response); a plain TCP check passes, because the relay accepts the
      connection before resetting it.
- [ ] `ansible/roles/adguard/templates/AdGuardHome.yaml.j2`: the comment above the
      `mc.woitzik.dev` rewrite says NPM's published 25565/25566 ports "have no actual stream
      config behind them". That contradicts #903 and ADR-055, which add the stream proxy.
      Update the comment.
- [ ] `terraform/stacks/network/qos.tf`: the comment says "68M of the 75 Mbit upload",
      while #1068, #1075 and the commit message give 74 Mbit/s measured. Settle the number.

### Smart home (Home Assistant)

Bedroom and office first, bought step by step. Thread (Matter over Thread) is the radio:
the OpenThread Border Router and the Matter server run on `rpi-srv-02` with a SONOFF
Dongle Plus MG24 (ADR-090, `docs/runbooks/thread-matter-setup.md`). Wi-Fi Matter devices
are avoided while phones and the TV sit on the FritzBox LAN and Home Assistant on VLAN 20.

- [ ] Thread border router and Matter server live, IKEA KAJPLATS bulbs commissioned,
      Tapo L900-5 TV backlight through the `tplink` integration
- [ ] Off-host backup of the Matter server's fabric state
      (`/mnt/ssd/thread-matter/matter-server` on `rpi-srv-02`); losing it means
      re-commissioning every device
- [ ] Companion app access past Authelia, needed for presence-based automations
- [ ] Automations: wake-up light, warm light at sunset, evening dim, movie mode with the TV
      light, everything off when nobody is home (Companion app zone or Wi-Fi)

Later upgrades, noted rather than bought:

- [ ] Broadlink RM Mini 3 to drive the under-bed SUNIX 5050 strip (IR remote, receiver
      "eye")
- [ ] IKEA MYGGSPRAY motion sensor for a night light under the bed
- [ ] IKEA ALPSTUGA CO2 sensor, shown as a light cue instead of a notification
- [ ] IKEA LILJEBAGGE radiator thermostat with a MYGGBETT window sensor
- [ ] mmWave presence sensing (for example a Meross Thread three-pack)
- [ ] Aqara LED Strip T2 if a better white than the Tapo RGB strip is wanted
- [ ] IoT VLAN 40 Wi-Fi through a VLAN-capable access point on the MikroTik, needed
      before more Wi-Fi devices are added

## Later

- [x] Publication hygiene: provider IDs, WAN details, audit lists and investigation
      diaries moved out of the public repo; it keeps architecture, code and decisions
- [x] README rewritten as an architecture and skills overview
- [ ] Deployable hostnames via a private kustomize overlay (ADR-048 follow-up)
- [x] Observability gaps: Traefik, Garage and log-shipper metrics; probes for Jellyfin and Nextcloud
- [x] SLO burn-rate rules aligned with the SRE workbook windows; annotations corrected
- [x] ~~IPv6 beyond ULA once the provider delegates a prefix~~ Won't do: no IPv6 in use;
      exit node intentionally unused.
