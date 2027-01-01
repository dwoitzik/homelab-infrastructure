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

| Area     | Change                                                                                                                                                                                                                              |
| -------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| TLS      | Wildcard renewal unblocked (cert-manager v1.14 → v1.19.6, DNS-01 egress); renewal-overdue alert; weekly report reads origin certificate expiry                                                                                      |
| Secrets  | External Secrets Operator reconnected to Vault after a hand-applied NetworkPolicy cut it off; sync-failure alert; ESO metrics scraped for the first time                                                                            |
| Policy   | Kyverno policies moved under GitOps, extended to init containers and the `security` namespace; drift CronJob for running pods                                                                                                       |
| CI       | Terraform plan/apply workflows restricted to the repository owner and to same-repo branches                                                                                                                                         |
| Backups  | Immich photo library mirrored nightly to the archive pool with 30 days of ZFS snapshots and a staleness alert                                                                                                                       |
| Services | OnlyOffice removed (unused); Enshrouded server checks Steam for new builds every 15 minutes                                                                                                                                         |
| Alerting | Drive wear reaches Discord in the weekly report and the monthly ssd-wear-check post; RESOLVED notifications delivered (group interval no longer outlives Alertmanager's resolved-alert GC); failed and missing PBS backup runs page |

## Now (November 2026)

### Storage wear: replace the host NVMe before it reaches 90 %

The Proxmox boot/VM drive passed 90 % rated wear on 2026-12-08 (91 % on 2026-12-10;
available spare still 100 %, no media errors). Only `NVMeWearCritical` (spare below 90 %
or 120 % used) pages.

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
- [ ] PBS offsite sync of the datastore (~238 GiB = ~256 GB, about $3.70/month on R2 after the 10 GB free tier; an earlier $3.40 counted GiB as GB): owner decision
- [x] kine datastore copied off-host every 6 h (`VACUUM INTO`, integrity-checked, rpi-srv-02 SSD), restore tested
- [x] Monthly restore test extended from Vault to a Postgres database (CNPG recovery into a scratch cluster); Vault half fixed to check the raft snapshot

### Security hygiene

- [x] Finish retiring the Atlantis deployment that GitHub Actions replaced (ADR-021),
      including its credentials. Server, config, dead GitHub token and webhook secret
      removed (ADR-021 "Retirement"); left: list HashiCorp Vault KV paths and remove any
      Atlantis-only entry
      Done 2026-12-10: no Atlantis path, policy or auth role left in HashiCorp Vault; the unused `rotation-scoped` write policy was removed.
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
- [x] Tempo 2.9 to 3.x: grafana/helm-charts deprecated the `tempo` chart at 1.24.4 (Tempo
      2.9.0) and it now lives in grafana-community/helm-charts, where 2.x and 3.x are
      majors. Tempo 2.9 gets security fixes only until 2026-12-31. Read the "Migrate to
      Tempo 3.0" guide first; nothing sends traces yet, so dropping the local trace data
      is acceptable if the block format does not carry over.
      Done: Tempo 3.1 (#1540).
- [x] Loki chart majors from grafana-community/helm-charts (7.x up to 21.x, Loki 3.7);
      grafana/helm-charts' own `loki` 7.x is the Enterprise Logs chart, not a successor.
      Done: chart 22.0.0 with Loki 3.7, unused nginx gateway removed (#1547).
- [x] Application majors (Jellyfin, Immich, Headscale) kept current by Renovate (Renovate
      auto-merge was stalled since 2026-11-15 by a wrong git author; Immich server and ML
      kept in lockstep by CI). Jellyfin 12 waits for an SSO plugin build
- [x] PostgreSQL 19 (released 2026-11-19): CNPG clusters 17 to 19 in place, one PR per
      cluster, pg-dump client first (#1585). Nextcloud and Paperless stay on 18 and
      Rybbit on 17, the majors their upstreams support or ship; Renovate holds those on
      the Dependency Dashboard. Revisit Nextcloud with Nextcloud 36, which lists 19.
      Done: all five CNPG clusters on 19.0 with identical row counts (#1668, #1672,
      #1673, #1675, #1677), Authelia's Pi standby reseeded on 19, Nextcloud 35 (#1679).
- [x] Delete the PostgreSQL 17 barman catalogs in Garage, `s3://cnpg-backups/<name>/postgres-<name>/`
      for authelia, firefly, n8n, scanopy and synapse (1308 objects, 923 MB, 732 MB of it
      n8n). Nothing archives there since the upgrades, so the ObjectStore retention no
      longer prunes them (`kubernetes/system/postgres/README.md`). Due after 2026-12-26 18:41 UTC: with the 7-day recovery
      window, no PITR target then predates the last upgrade (authelia, first pg19
      recoverability point 2026-12-19 18:40 UTC). Check `kubectl -n database get
      objectstore -o yaml` (`status.serverRecoveryWindow`) before deleting.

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
- [x] Drill the external-secrets alerts: `ExternalSecretNotSyncing` and its `absent()` partner
      `ExternalSecretsMetricsMissing` (`silent-failure-alerts.yml`) have never been seen to
      fire. Break the `vault` ClusterSecretStore auth on purpose (for example point it at a
      non-existent Kubernetes auth role), confirm the critical alert reaches ntfy after its
      30 minutes, restore, confirm it resolves. Then scale the controller to zero for the
      `absent()` alert. Record the result in the LEDGER. Raised by a reader of the Vault
      goroutine-leak post (2026-12-03).
      Done 2026-12-10: both fired and reached Discord (Alertmanager routes to Discord, not ntfy). A store-wide failure is now one message (#1576); the `absent()` alert no longer fires for an hour after every controller restart (#1578).
- [x] Decide control-plane isolation for `vm-srv-k3s-11`. The `NoSchedule` taint set after the
      2026-06-18 load-90 incident (archive ROADMAP-2026-08) is gone: by 2026-09-09 all three nodes
      had zero taints (commit 1027b7df), and on 2026-12-03 k3s-11 ran 25 `apps` pods plus velero,
      monitoring, argocd and database pods. No ADR or LEDGER entry records the removal. Either
      re-taint and move the apps off (check the PVCs pinned to k3s-11 first, e.g. vaultwarden
      dd96b9c4), or write an ADR that accepts a schedulable server node and add the
      load/eviction alerts that make that safe.
      Done: stays schedulable, protected by kubelet eviction (disk thresholds restored, #1559) and memory/load/pressure alerts (ADR-093, #1565).

### Raspberry Pi SSD

- [x] Boot rpi-srv-02 from its SSD instead of the SD card (SD card stays as boot fallback,
      `docs/runbooks/rpi-srv-02-ssd-boot.md`)
- [x] Use it as a second, physically separate backup target for small critical state
      (Vault, Vaultwarden, Headscale, kine, database dumps)
      Done: daily Vault raft snapshot and Postgres dumps to `/mnt/ssd/critical-state`, 7 days, `CriticalStateCopyStale` (#1553); kine, Headscale and Vaultwarden were already there.
- [x] Evaluate running Prometheus there to take ~8 GB/day off the host NVMe and keep
      alerting alive during a host outage
      Done: rejected. Prometheus writes already left the NVMe (ADR-089) and the TSDB does not fit the SSD (ADR-095).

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

- [x] `renovate.json`: the `timestamp-optional` rule for updates without a release
      timestamp matches `["digest", "pin"]` only. Check whether `pinDigest` updates for
      GitHub Actions (from `helpers:pinGitHubActionDigests`) can sit on a pending
      `renovate/stability-days` check the same way (renovatebot/renovate#45236 names
      `pinDigest` explicitly) and add it to the rule if so.
      Done: `pinDigest` added (#1532).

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
- [x] Probe `mc.woitzik.dev` from outside. STEADY-STATE.md says it is not probed, so this
      outage paged nobody. Use a server-list ping with `mc.woitzik.dev` in the handshake (TCP
      connect plus status response); a plain TCP check passes, because the relay accepts the
      connection before resetting it.
      Done: blackbox `minecraft-external` sends a server-list ping through the relay with the
      playit hostname in the handshake (35252 and 25565) and passes only on a real status
      answer; `minecraft-external-dns` checks the public SRV of `mc.woitzik.dev`. Alert
      `MinecraftExternalProbeFailed` (warning, Discord). A ping naming `mc.woitzik.dev`
      would fail permanently until the item above is fixed, so it is not alerted on; when
      that item is fixed, add `mc.woitzik.dev` to the module's handshake.
- [x] `ansible/roles/adguard/templates/AdGuardHome.yaml.j2`: the comment above the
      `mc.woitzik.dev` rewrite says NPM's published 25565/25566 ports "have no actual stream
      config behind them". That contradicts #903 and ADR-055, which add the stream proxy.
      Update the comment.
      Done (#1580).
- [x] `terraform/stacks/network/qos.tf`: the comment says "68M of the 75 Mbit upload",
      while #1068, #1075 and the commit message give 74 Mbit/s measured. Settle the number.
      Done: 74 Mbit/s measured (#1075), 68M is about 90% of it.

### Smart home (Home Assistant)

Bedroom and office first, bought step by step. Thread (Matter over Thread) is the radio:
the OpenThread Border Router and the Matter server run on `rpi-srv-02` with a SONOFF
Dongle Plus MG24 (ADR-090, `docs/runbooks/thread-matter-setup.md`). Wi-Fi Matter devices
are avoided while phones and the TV sit on the FritzBox LAN and Home Assistant on VLAN 20.

- [x] Thread border router and Matter server live, IKEA KAJPLATS bulbs commissioned,
      Tapo L900-5 TV backlight through the `tplink` integration
      Done: live since ADR-090.
- [x] Off-host backup of the Matter server's fabric state
      (`/mnt/ssd/thread-matter/matter-server` on `rpi-srv-02`); losing it means
      re-commissioning every device
      Done: nightly archive of the fabric and the Thread dataset to a Velero-backed PVC, `ThreadMatterBackupStale` (#1539, #1572).
- [x] Companion app access past Authelia, needed for presence-based automations
      Done (ADR-092).
- [x] Automations: wake-up light, warm light at sunset, evening dim, movie mode with the TV
      light, everything off when nobody is home (Companion app zone or Wi-Fi)
      Done: all running on Home Assistant; the wake-up light stops as soon as the lamp is switched off.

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

### Found by the blog and video fact audit (2026-12-09)

A fact audit of the woitzik.dev posts and the Woitzik Labs video scripts checked their
claims against this repo and the live lab. These are the places where repo docs,
comments or PR text contradict the code or the live state. Each item was re-checked
against `main` on 2026-12-09; items marked "reported by audit, re-verify" depend on
live state that was not re-read for this list.

Live-state drift and monitoring gaps:

- [x] NVMe wear at 91 % notifies nobody. Since #1392 only `NVMeWearCritical` (spare
      < 90 % or wear >= 120 %) is routed to Discord; `NVMeWearWarning` fires but stays in
      the Alertmanager UI and the weekly report. The "Done in this review" table above
      still says "Drive-wear warnings reach Discord", the storage-wear section still says
      80 % with 90 % around the end of December, and the header comment of
      `ansible/roles/ssd_wear_check/templates/ssd-wear-check.sh.j2` still describes the
      old ">= 90% used or spare < 10%" trigger. Decide how the current level reaches a
      human and update all three. Wear figure reported by audit, re-verify.
      Done: `NVMeWearWarning` stays unrouted on purpose; the weekly report (now with available spare) and the monthly ssd-wear-check post carry the level, only `NVMeWearCritical` pages (#1557).
- [x] NVMe writes on 2026-12-08 and 2026-12-09 ran at about 3x the level after #1027 and
      the 2026-11-29 changes (334 GB on 2026-12-08, mostly k3s VM disks). Not investigated.
      Reported by audit, re-verify.
      Done: Renovate runs overran the one-hour App token (changelogs for the v45 PR, CPU-throttled), failed with 401 and re-hashed every platform build of the hashicorp/aws 6.x provider (about 13 GB) on each retry. Fixed in #1579; the first run after it took 14.5 minutes with no 401. Daily host writes are back at 107 to 125 GB (309 GB on the worst day).
- [x] `kubernetes/system/cert-manager/application.yml` has no `CreateNamespace=true`
      (only `ServerSideApply=true`). The `cert-manager` Namespace comes from
      `kubernetes/system/infrastructure/pod-security-standards.yml` in a different
      Application with no sync-wave ordering, so a from-scratch bootstrap can fail if
      cert-manager syncs first.
      Done (#1534).
- [x] No role installs `nfs-common` on the k3s nodes (only `nfs_server` and
      `home_assistant` do), while every `nfs-client` PVC and the static Garage PV mount
      NFS. A rebuilt node from a minimal image would not mount them.
      Done: `k3s_node_tuning` installs it (#1535).
- [x] `terraform-routeros/routeros` is pinned to 1.99.1. Upstream has had no commit since
      2026-03-16 and issue #1020 "Abandoned?" is open. Supply risk for every network stack
      change; decide on a fork or a migration path.
      Done: stays pinned, fork only on named triggers, provider releases never auto-merged (ADR-094, #1573).
- [x] IngressRoute `vault-main` (`kubernetes/system/other-ingressroute.yml`,
      `secrets.woitzik.dev`) may be dead: `kubernetes/system/vault/network-policies.yml`
      has default-deny ingress and allows only the `vault` and `external-secrets`
      namespaces, not Traefik in `kube-system`. Untested; either allow Traefik or remove
      the route.
      Done (#1533).
- [x] The CrowdSec bouncer key Secrets (`crowdsec-bouncer-key` for Traefik,
      `crowdsec-bouncer-key-traefik` for the LAPI) are referenced but not defined by any
      ExternalSecret or manifest. Hand-made, so a rebuild loses them.
      Done: both Secrets come from Vault `secret/crowdsec` through ExternalSecrets (#1561).
- [x] `pve-config-backup.service` (`ansible/roles/pve_host_backup`) has no `OnFailure=`.
      The follow-up was tracked as REL-076, which no longer exists anywhere.
      Done: last-success metric and `PveConfigBackupStale` (36 h) instead of an `OnFailure=` with nothing to notify (#1537).
- [x] CoreDNS cache: e08960fe says the cache TTL went from 30 s to 300 s, but no file in
      that commit changes CoreDNS (k3s rewrites its own manifest) and the live value is
      back at 30. Untracked. Reported by audit, re-verify.
      Done: stays at the k3s default 30 s. The 300 s was an untracked `kubectl patch` that k3s reverted, and `coredns-custom` cannot add a second `cache`. Upstream load is about 100k queries/day, down from 1.2M in June.
- [x] `onboot`: `docs/compute-nodes.md` and `docs/OPERATIONS.md` say every VM/LXC has
      `onboot=1` (re-verified live), but `pve_onboot_status` shows `lxc/100` at 0.
      Reported by audit, re-verify.
      Done: docs name the CT 100 exception; `PveGuestOnbootDisabled` catches a running guest at 0 (#1546).
- [x] Vault runs with 2 of 3 key shares; no current doc records the key split (an old
      comment said 3 of 5). Reported by audit, re-verify, then document it in
      `DISASTER-RECOVERY.md`.
      Done: split and every copy recorded in DISASTER-RECOVERY.md §4 (#1560); the shares no longer go to R2 (#1575).

Wrong docs and ADRs:

- [x] `docs/compute-nodes.md`: ZFS ARC row says `zfs_arc_max=16GB` (live-verified), but
      `pve_power_zfs_arc_max_bytes` is 4 GiB; dirty data says "no longer overridden" (4 GB
      default), but `pve_power` sets `zfs_dirty_data_max` to 256 MiB (and
      `docs/OPERATIONS.md` still has the older 1 GB); `ct-srv-nfs-01` listed with 2 GB,
      `lxc.tf` has 4096; `vm-srv-k3s-11` listed with 4 cores / 12 GB, `vm.tf` has 6 cores /
      14336; line 37 calls k3s-11 "control-plane + etcd" although line 31 and ADR-015 say
      SQLite/kine; both Raspberry Pis "128 GB SD card", but rpi-srv-02 boots from its USB
      SSD; the guest table has no `ct-srv-rybbit-01`.
      Done (#1552).
- [x] `docs/k3s-architecture.md`: k3s-11 at 4 vCPU / 12 GB; `vm.tf` has 6 cores / 14336.
      Done (#1552).
- [x] `docs/HARDWARE.md`: the "Replacement trigger" still says replace at
      `percentage_used >= 90`, although #1392 kept the drive and changed the alerts; "Still
      open" says `node-exporter-pve` is down and blocked by `fwd_04a_srv_monitoring`
      (same in `docs/STEADY-STATE.md` around lines 98-112, ADR-050 and ADR-053), but the
      rule is imported and `NVMeWearWarning` fires; SABnzbd scratch is still "host tmpfs
      (20 GB)", but it is a ZFS dataset since ADR-073.
      Done (#1552, #1564).
- [x] `docs/backup-strategy.md`: Velero "Daily at 03:00", `schedule.yml` runs at
      `0 5 * * *`; stage 3 says "neither offsite leg is currently active", the intro says
      the R2 leg is active.
      Done (#1552).
- [x] `docs/OPERATING-MODEL.md`: Kyverno "runs in Audit mode only", the policies use
      `validationActions: [Deny]`; the Discord list still names `KubePodCrashLooping` and
      `KubeJobFailed`, dropped in #575; "41 live Applications" (61 live, reported by
      audit); one critical certificate alert named, there are four
      (`CertManagerCertNotReady`, `CertManagerRenewalOverdue`, `TLSCertExpiringImminent`,
      `K3sCertificateExpiringSoon`).
      Done (#1552).
- [x] `docs/STEADY-STATE.md` (Quarterly): the DR game day is "not yet automated", but the
      `dr-game-day` CronJob exists since #576.
      Done (#1552).
- [x] ADR-004 is still "Accepted" and describes PBS as the LXC `ct-mgmt-pbs-01` with an
      active Google Drive sync and a Healthchecks.io ping. PBS is host-native and the sync
      cron is disabled (REL-051). Mark it superseded or add a status note.
      Done (#1548).
- [x] ADR-005, ADR-016 and `kubernetes/system/nfs-provisioner/README.md` call `nfs-client`
      the default StorageClass; the chart sets `defaultClass: false` and `local-path` is
      the default.
      Done (#1552, #1564).
- [x] ADR-016: `nfs-client` durability "depends entirely on `ct-srv-nfs-01`'s own ZFS
      redundancy", but `/nfs-data` is on `local-lvm`, not ZFS (`docs/compute-nodes.md`
      says so).
      Done (#1564).
- [x] ADR-055: says the `npm` container "had never published the stream ports at all";
      it published 25565/25566 from early April 2026 (6d9ef631) until #600 (ac38e6c9,
      2026-08-28). The path diagram puts "CrowdSec in front" of the stream proxy, but
      CrowdSec on the DMZ proxy only reads the HTTP fallback log and `auth.log`, so stream
      traffic produces no detections (the nftables bouncer only applies existing
      decisions). The Decision routes LAN players through the proxy, but AdGuard rewrites
      `mc.woitzik.dev` straight to the game LXC (10.0.30.3).
      Done (#1564).
- [x] `docs/garage-velero-design-2026-07-17.md`: lists `garage-data` as `nfs-client`, it is
      a static PV (`storageClassName: ""`); it says the 07-12 corruption was in
      `db.sqlite` (metadata on `local-path`) and later that it "was on NFS-backed data".
      Done (#1552).
- [x] `docs/vault-terraform-plan-2026-07-17.md`: the proposal has no ROADMAP entry, and
      the policy names in it do not match the live policies (reported by audit,
      re-verify). Track or archive it.
      Done: archived to `docs/archive/` (#1552).
- [x] ADR-014 step 0 (clear the `home.lan` search domain) has no record of being run;
      059ba84f (2026-08-13) says the k3s pods inherited `woitzik.dev`. Add a note on what
      happened to step 0.
      Done (#1564).
- [x] ADR-024: the `vm-211-disk-1` follow-up (attach in `vm.tf`) is still open, and the ADR
      still describes a hostPath mount; #1176 moved it to a local PV.
      ADR corrected (#1564); attaching `vm-211-disk-1` in `vm.tf` is still open.
      Done: declared as `scsi1` in `vm.tf`; plan shows no changes (`disk` is ignored).
- [x] ADR-022 is "Accepted (decision only, migration not yet executed)"; ADR-029 chose a
      warm standby instead. Mark it superseded by ADR-029.
      Done (#1548).
- [x] ADR-040 says keys ending `.override`; `coredns-custom.yml` uses
      `woitzik-dev-internal.server`.
      Done (#1564).
- [x] ADR-034: the watchdog backoff "15/30/60/120/240 minutes" does not match
      `pve-watchdog.sh.j2` (`MAX_BACKOFF_MIN=480`, initial 60, reset to 30, and the script
      comments contradict each other). The RAPL section calls world-readable `energy_uj`
      "not a security trade-off"; the kernel made it root-only for PLATYPUS
      (CVE-2020-8694, AMD: CVE-2020-12912). Address it or record the accepted risk.
      Done: correction section for both (2026-12-10), RAPL counters group-readable
      via the `rapl` group (2026-12-13, see the ADR's update section).
- [x] ADR-030: "MetalLB itself refuses connections from any other source IP";
      `loadBalancerSourceRanges` is enforced by kube-proxy, not MetalLB.
      Done (#1564).
- [x] ADR-036: Consequences still lists the `topologySpreadConstraints` manifest PRs as
      pending, while the ADR's own correction chose `nodeAffinity` and no
      `topologySpreadConstraints` exist in the repo.
      Done (#1548).
- [x] ADR-069: content depot given as 8.16 GB in one place and 8.16 GiB in another; Steam
      reports 8,049,323,351 bytes (reported by audit). Settle the number and the unit.
      Done (#1548).
- [x] ADR-028: a "191MB leftover workspace" containing "~195MB of database dump
      tarballs". Settle the sizes.
      Done (#1548).
- [x] ADR-037: "16 GB more headroom than actually existed", but its own numbers (ARC
      assumed 4 GB, actual 16 GB) give 12 GB.
      Done (#1548).
- [x] ADR-071 and #964: "thirteen images across nine roles" carried a floating or no tag;
      the diff has 13 such lines in 7 roles (adguard, mikrodash, minecraft,
      monitoring_agent, nginx_proxy_manager, rybbit, unbound). The other changes in the PR
      only added digests to already-tagged images.
      Done (#1548).
- [x] ADR-082 and `ansible/roles/k3s_auto_upgrade/defaults/main.yml`: PBS backup "on odd
      days at 03:00"; it runs daily since #1289 (`pbs_vzdump_schedule: "*-*-* 03:00:00"`).
      Done (#1548).
- [x] Smart home list above: "Companion app access past Authelia" is done (ADR-092
      amendment) but unchecked.
      Done.

Wrong code comments, PR and commit text:

- [x] `terraform/stacks/proxmox/vm.tf` (around line 43) and `lxc.tf` (around 720-729):
      `cpuunits` 2048 is "2x the default 1024"; with cgroup v2 the Proxmox default is 100.
      Done (#1558).
- [ ] `terraform/stacks/network/ipv6_network.tf` (around line 55): `/ipv6/nd set ...
      advertise=no` is not a valid RouterOS property, and the comment says ND is not
      exposed in the provider; `routeros_ipv6_neighbor_discovery` exists in 1.99.1. The
      ether1 RA suppression is not in Terraform. Model it there.
      Comment corrected (#1558); modelling the ether1 RA suppression needs an import through an apply and is still open.
- [x] `scripts/check-host-memory-overcommit.py` header: VM `dedicated` "pre-allocated" as
      a host reservation (the VMs balloon, ADR-037), and the history comments call k3s-13
      an etcd member.
      Done (#1558).
- [x] `kubernetes/apps/network-policies-egress.yml` (around line 413): the in-cluster
      Service is "outside allow-egress-homepage-lan's 10.0.0.0/8"; the Service CIDR
      10.43.0.0/16 is inside it.
      Done (#1558).
- [x] `kubernetes/system/monitoring/application.yml` (around line 382): k3s-13 "4GB,
      smallest node"; `vm.tf` gives it 8192, the same as k3s-12.
      Done (#1558).
- [x] `kubernetes/system/postgres/postgres-monitoring.yml` header: `podMonitorRelabelings`
      "only rewrites already-scraped samples"; they are target relabelings applied before
      the scrape.
      Done (#1558).
- [x] `kubernetes/system/argocd/argocd-cm.yml:13`: garbled comment "Default is 180s of
      every 30s→3m polling loop".
      Done (#1558).
- [x] `kubernetes/apps/homepage/homepage.yml:192`: Open WebUI described as
      `gemma2:27b`; `ollama_models` has `qwen2.5:7b-instruct` and `minicpm-v`.
      Done (#1558).
- [x] `kubernetes/apps/trivy-operator/trivy-operator.yml` (around line 179): calls
      aquasecurity/trivy-operator#1696 and #744 open; both are closed.
      Done (#1558).
- [x] `kubernetes/apps/renovate/renovate.yml` (around line 190) and #358: "~30-40Mi over
      the 2Gi cap"; the quoted 2054-2064Mi is 6-16Mi over.
      Done (#1558).
- [x] `kubernetes/system/monitoring/snmp-exporter.yml` header: community
      "homelab-monitor", but the scrape uses the bundled default (`public_v2`); it works
      only because `snmp.tf` also defines `public`.
      Done (#1558).
- [x] Immich tunnel path: #716 describes photos traffic arriving at Traefik through the
      tunnel, #1066 says the tunnel went straight to `immich-server:2283` and bypassed
      Traefik. Settle which was true and when.
      Done (#1558).
- [x] Commit bb67c039 (#96): the body says redis-authelia "failed admission outright", its
      own diff comment in `kubernetes/system/redis/redis.yml` says the change never
      rolled to that pod.
      Closed: the wording is only in that commit or PR and is not repeated in the repo.
- [x] Commit 73bed066 (#553) says ESO "already runs on a separately scoped credential"; it
      read a root token until #1306.
      Closed: the wording is only in that commit or PR and is not repeated in the repo.
- [x] PR #1020: cert-manager#7549 "not backported"; it was (v1.17.1 via #7565, v1.16.4
      via #7566).
      Closed: the wording is only in that commit or PR and is not repeated in the repo.
- [x] Commit 50f17c86 says Service `external-atlantis` was "never defined anywhere in the
      repo"; #288 (5fe0a826) added it.
      Closed: the wording is only in that commit or PR and is not repeated in the repo.
- [x] Commit 298e8868 (#1332) says the old scrub "ran through" the Sunday verify; the PR
      body says "close to" it (00:24 plus about 6 h ends before 06:30).
      Done (#1558).

### Found while scripting videos V6, V8 and V9 (2026-12-10)

Same method as the list above: docs, comments or ADRs that contradict the code or a
read-only live check. Nothing here is fixed yet.

- [x] Traefik and `Upgrade: tailscale-control-protocol`: the `headscale.yml` comment on
      `headscale-dmz-lb`, `nginx_proxy_manager/templates/headscale.conf.j2:5-9` and
      `terraform/stacks/cloudflare/main.tf:77-78` say Traefik drops the header. Read-only
      check 2026-12-10 against the LAN route (10.0.20.200): over HTTP/1.1 Headscale answers
      400 `missing Tailscale handshake header` (header arrived); over HTTP/2, and without the
      header, 500. So it is lost only over HTTP/2 (traefik#12609). Rehearsal 1 of ADR-088
      also moved both Pis through Traefik. Reword the comments; the DMZ path is still needed
      because the Cloudflare Tunnel cannot carry TS2021.
      Done (#1543).
- [x] ADR-088 Decision 2 and the failover runbook's "Known gaps" say the Pi's certificate
      copy stays valid "30 to 60 days" after the cluster dies. With a 90-day Let's Encrypt
      certificate renewed 30 days before expiry it is 30 to 90 days (77 days left on
      2026-12-10).
      Done (#1548).
- [x] `docs/decisions/README.md` still lists ADR-029 as "standby not usable yet" and ADR-022
      as "decision only". ADR-022 was never executed and is not marked superseded.
      Done (#1548).
- [x] ADR-059 "Relates to ADR-022 (headscale runs off-cluster)": Headscale runs in k3s.
      Done (#1548).
- [x] Headscale `config.yml:12` still sets `private_key_path` (`private.key`), which 0.29 no
      longer has.
      Done (#1549).
- [x] ADR-001 says Unbound "runs as a systemd service"; the `unbound` role runs it in Docker
      (`klutchell/unbound`).
      Done (#1548).
- [x] ADR-002 says Keepalived "performs active health checking via VRRP"; there was no DNS
      check until #1042 (`chk_dns`). It also calls AdGuard sync "continuous"; adguardhome-sync
      runs every 15 minutes.
      Done (#1548).
- [x] `ansible/roles/unbound/templates/unbound.conf.j2` comment (2026-07-07) says DHCP handed
      out `home.lan`; the corrected `terraform/stacks/network/dhcp.tf` comment (2026-07-10)
      says DHCP was never the source (Proxmox cloud-init search domain).
      Done (#1558).
- [x] Unbound `mem_limit: 256m`, but the configured caches add up to about 416 MB. Live use
      was 63 MiB on 2026-12-10, so this is latent.
      Done: caches halved, `mem_limit` 512m, rolled one Pi at a time (#1556).
- [x] Commit 94c17777 calls the Unbound container's `dig` "busybox"; it is ldns 1.9.2 (rejects
      `+short`, ignores `-p` after the server).
      Closed: the wording is only in that commit or PR and is not repeated in the repo.
- [x] ADR-004 still describes the rclone-to-Google-Drive offsite job as the plan of record;
      the cron task in `ansible/roles/pbs/tasks/main.yml` is `state: absent`.
      Done (#1548).

### Found while working the list (2026-12-10)

- [x] Rekey Vault (`vault operator rekey -verify`, new shares into Ansible Vault and
      `vault-unseal-keys`): two shares sat in every R2 offsite backup until #1575, next to
      the raft snapshot.
      Done: 3 shares, threshold 2. The old shares stay as `vault_unseal_key_*_previous`
      because raft snapshots in backups taken before the rekey need them.
- [ ] Delete `vault_unseal_key_*_previous` from Ansible Vault once no backup from before
      the rekey (2026-12-19, about 23:00 UTC) is left. Due 2027-01-11: the last pre-rekey
      Velero backup (`manual-velero-1145-20261219`) expires 2026-12-26 20:02 UTC, but
      Vault's raft volume is a local-path PVC on vm-srv-k3s-11, so its PBS image holds it
      too, and `keep-weekly=4` keeps the 2026-12-13 snapshot until the 2027-01-11 run.
      Check `kubectl -n velero get backups.velero.io` and the PBS list for VM 211 first.
- [x] RAPL `energy_uj` is world-readable on the host and inside every LXC, the DMZ ones
      included (PLATYPUS side channel, ADR-034 amendment): group-only udev rule.
      Done (#1606): the unprivileged LXCs, DMZ included, can no longer read it.
- [x] Router RouterBOOT firmware is 7.19.4 while RouterOS is 7.24.1
      Done: `router_auto_upgrade` keeps RouterOS and RouterBOOT current at night
- [x] Terraform: the network state was written by 1.14.9, `atlantis_terraform_version`
      and CI pin 1.10.5. The toolbox is now built from `hashicorp/terraform` (1.17.3),
      CI pins the same version, and `scripts/check-terraform-version.sh` fails CI when
      they differ
- [x] `vm.tf`: live `scsi0` on k3s-11 has `mbps_wr=150/200`, the code says 50/75
      (`disk` is in `ignore_changes`)
      Done: code says 150/200; k3s-12/13 match live at 100/150.
- [x] Immich rate limit keys on `Cf-Connecting-Ip`; LAN requests carry no such header
      and may share one bucket (unverified)
      Done: confirmed live (a burst from one LAN host got a second LAN host 429s, a
      distinct header did not). The Immich, Jellyfin and Rybbit routes now key tunnel
      requests (from the cloudflared pods) by the header and direct ones by address.
      Limit: the router masquerades Heimnetz, MGMT and Admin traffic to the server VLAN
      (`srcnat_masquerade_*_to_srv`), so those clients all arrive as 10.0.20.1 and still
      share one bucket; only server-VLAN hosts get their own (tailnet clients come through
      the subnet router's SNAT). Before the tests, websecure had served about two 429s in
      30 days, so the shared bucket is not hurting anyone today.
- [x] `HomeAssistantBackupStale` may measure the copy to NFS rather than Home
      Assistant's own backup (all tars carry the copy's mtime)
      Done: on the NFS server every tar carries the copy's mtime, while the metric
      happened to read HA's mtime through the client's attribute cache. The script now
      reads HA's own backup directory, and `HomeAssistantBackupCopyStale` covers the copy.
- [x] Renovate Dependency Dashboard (#1119) has not been updated since 2026-12-07.
      Done: updates again since the run-length fix (#1579).
- [x] RouterOS rule `fwd_09g` comment still says "promtail push" (Alloy since #1571)
      Done: comment says Alloy now.
- [x] First Velero pod-volume backup of the `thread-matter-backup` PVC: confirm it is in
      `daily-backup` and `daily-offsite`.
      Done: in both (2026-12-15).
- [x] `daily-backup` ended PartiallyFailed on 2026-12-12 and 2026-12-15 because a Renovate
      auto-merge replaced a pod during the backup.
      Done: emptyDirs are skipped and nothing auto-merges from 02:00 to 06:00 UTC (#1630).

### Found while fact-checking videos and a reader comment (2026-12-22)

Read-only findings from the blog and YouTube sessions. Nothing was changed.

- [x] Immich library snapshots on rpi-srv-02 keep one day instead of 30. Live on
      2026-12-22 `/mnt/ssd/immich-library/snapshots/` holds exactly one snapshot
      (`20261222-013007`) although the journal shows twelve successful runs. Cause: the
      prune cron in `ansible/roles/immich_library_mirror_target/tasks/main.yml:23-32`
      tests `find "$d" -maxdepth 0 -mtime +30`, and `immich-library-backup.sh.j2` copies
      with `rsync -rltH`, so `-t` gives every snapshot directory the source directory's
      mtime (2026-10-18). Every snapshot is "older than 30 days" from day one and the
      05:15 cron removes all but the newest. Fix: take the age from the directory name
      (`YYYYmmdd-HHMMSS`) instead of the mtime, then add a snapshot-count metric and an
      alert below 2. The stale alert cannot see this because every run succeeds. The
      README and script header promise a recovery window that does not exist today.
      Done (#1813, #1814, #1831): age comes from the directory name, retention is 7 days, and
      files over 100 MiB go to the archive pool.
- [ ] Same host: `immich_offsite_backup` is not rolled out (`/etc/immich-offsite-backup`
      missing, no timer; matches #1697) and `/mnt/ssd` is 88 % full (78 of 94 GB, library
      76 GB). Thirty hardlinked snapshots need headroom for changed files; check before
      the prune fix lands.
- [x] `DOCKER-USER` on ct-dmz-proxy-01 is empty. `iptables -L DOCKER-USER -n` and
      `nft list chain ip filter DOCKER-USER` show no rules; the role
      (`ansible/roles/nginx_proxy_manager/tasks/main.yml:96-115`, #603) wants ACCEPT for
      tcp 80/81 from 10.0.0.0/8 and DROP for the rest. Likely cause: the rules are
      inserted with `ansible.builtin.iptables` and never persisted; the LXC booted on
      2026-12-04 17:37 and Docker restarted on 2026-12-12. Only 443 is forwarded from
      outside (#654), so this is the second layer, not the first. Fix: persist the rules
      (own nftables table with a unit, as on the Pis, or a unit ordered after
      docker.service) and add a "DOCKER-USER has rules" check to
      `crowdsec-healthcheck.sh`. Not checked: whether `ansible_drift_check` reports it.
      Before fixing, save the empty-chain output: the planned NPM + CrowdSec video uses
      it as evidence.
      Done: `npm-docker-user.service` restores the rules with Docker, and
      `NPMAdminPortUnguarded` fires when they are missing.
- [x] No `absent()` alert for `/mnt/ssd` on rpi-srv-02. `HostFilesystemReadOnly`
      (`kubernetes/system/monitoring/silent-failure-alerts.yml:393`) only fires while the
      series exists; if the mount disappears, only the 36 h stale alerts remain.
      Suggested: `absent(node_filesystem_readonly{instance="10.0.20.3:9100",
      mountpoint="/mnt/ssd"})` with `for: 10m`. Raised by a reader on dev.to.
      Done: `BackupSSDNotMounted`.
- [x] `kubernetes/apps/immich/README.md` ("Known gotchas") and ADR-061 state as fact that
      the Immich app refuses sync and upload against an older server ("the app-side
      guard"). The app source only sets `VersionStatus.serverOutOfDate` for display, and
      the upstream upgrade docs call the app compatible with the current and prior major.
      Proven is the observation (twice app ahead of server, twice aligning fixed it).
      Reword both to "observed twice, mechanism not confirmed upstream". The blog post
      was corrected on 2026-12-22.
      Done: both say it is observed, not confirmed.

## Later

- [x] Publication hygiene: provider IDs, WAN details, audit lists and investigation
      diaries moved out of the public repo; it keeps architecture, code and decisions
- [x] README rewritten as an architecture and skills overview
- [ ] Deployable hostnames via a private kustomize overlay (ADR-048 follow-up)
- [x] Observability gaps: Traefik, Garage and log-shipper metrics; probes for Jellyfin and Nextcloud
- [x] SLO burn-rate rules aligned with the SRE workbook windows; annotations corrected
- [x] ~~IPv6 beyond ULA once the provider delegates a prefix~~ Won't do: no IPv6 in use;
      exit node intentionally unused.
