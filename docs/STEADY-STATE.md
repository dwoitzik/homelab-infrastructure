# Steady state

This document marks the end of active recovery mode. The cluster was rebuilt from a
real disaster (`DISASTER-RECOVERY.md`, `phase8/LEDGER.md`) and has since been hardened,
audited, and given real self-checking mechanisms. This is what "done" looks like day to
day: what runs itself, what still needs a human, what the alerts mean, and the rhythm
that keeps it that way.

## What runs itself

### GitOps and deployment

- ArgoCD (`kubernetes/apps/*` via the `homelab-apps` ApplicationSet, plus standalone
  system Applications) reconciles every merge to `main` automatically, `selfHeal: true`
  reverts live drift back to git for anything it manages.
- Renovate opens dependency-update PRs on its own schedule. CI runs on every PR;
  merging is a human decision (see below), but the PR itself needs no manual creation.
- The GitHub Actions self-hosted runner (`ct-srv-atlantis-01`, ADR-021) handles
  Terraform plan on PR comment (`atlantis plan -d <stack>`) automatically.

### Backups

- Velero: daily backup to Garage (in-cluster S3) + daily offsite to Cloudflare R2, with
  `r2-usage-guard` automatically pausing the offsite leg before hitting R2's free-tier
  cap rather than failing loudly or running up a bill.
- PBS/`vzdump`: host-level VM/LXC backup, every 2 nights (throttled, `bwlimit`/`ionice`
  tuned to not compete with foreground I/O).
- CNPG `ScheduledBackup`s for every Postgres cluster (`authelia`, `n8n`, `synapse`,
  `firefly`) to Garage via WAL-G.
- A monthly `monthly-restore-test` CronJob actually exercises a Velero restore, not
  just confirms a backup file exists.

### Certificates and secrets

- cert-manager renews the wildcard cert automatically via Let's Encrypt DNS-01
  (Cloudflare). No manual renewal step exists or should ever be needed.
- External Secrets Operator syncs from Vault into Kubernetes Secrets on a refresh
  interval — editing a value in Vault propagates without a redeploy.

### Monitoring and self-checking

- Prometheus/Alertmanager/Grafana: metrics, alerting rules, dashboards.
- The dead man's switch: Alertmanager routes the always-firing `Watchdog` alert to a
  webhook that pings healthchecks.io every ~5 minutes (`heartbeat` receiver in
  `kubernetes/system/monitoring/alertmanager-config.yml`). If Prometheus, Alertmanager,
  egress or the cluster itself stops working, the pings stop and healthchecks.io pages
  from outside. The ping URL lives in the hand-created Secret
  `monitoring/cluster-dead-mans-switch` (key `ping-url`).
- The declared-vs-live drift guard (`.github/workflows/drift-check.yml`, ADR-027) runs
  every 30 minutes, comparing every standalone manifest under `kubernetes/system/`
  against the live cluster and alerting if something merged to git was never actually
  applied — built after this exact gap took down the dead man's switch itself for
  days undetected.
- The Terraform drift check (`.github/workflows/terraform-drift.yml`) runs daily: a
  read-only `terraform plan -detailed-exitcode` of `main` for the network and proxmox
  stacks, plus a list of router firewall rules that are not in Terraform state.
- Blackbox external probing checks the 2 hostnames on ADR-033's public allowlist
  (`photos.woitzik.dev`, `headscale.woitzik.dev`) for real external reachability and
  TLS expiry. `mc.woitzik.dev` (Minecraft, via the playit.gg tunnel, a separate
  non-Cloudflare exposure path) is the third public hostname. It is probed the way
  players reach it: a Minecraft server-list ping through the playit relay to
  `doing-sigma.gl.joinmc.link` on 35252 (the target of `mc.woitzik.dev`'s SRV record,
  which is where a join lands) and 25565 (the bare playit hostname), with that
  hostname in the handshake, plus a check through 1.1.1.1 that the public SRV record
  still points there (jobs `minecraft-external` and `minecraft-external-dns`, alert
  `MinecraftExternalProbeFailed`). A status ping that names `mc.woitzik.dev` itself is
  not probed: the playit relay routes on the handshake hostname and does not know that
  name (an "Offline" placeholder on 25565, a reset on 35252), so the server list likely
  shows the server offline while a join, which uses the SRV target, works
  (`docs/ROADMAP.md`). An alert on that would fire permanently until the hostname is
  registered with playit. `claude.woitzik.dev`'s ADR-032 tunnel was applied once
  and destroyed by the very next apply (ADR-033); it has no public DNS record and no
  running `cloudflared` connector as of 2026-08-23 — corrected here after that stale
  claim was found and verified against live state.
- Weekly Discord self-report summarizes cluster health every Monday morning.
- kube-bench runs a CIS benchmark scan daily.
- Container vulnerability scanning runs in CI (`aquasecurity/trivy-action`) on every
  PR. The in-cluster `trivy-operator` is **paused** (`replicas: 0`, ADR-057) — its
  event-triggered rescan storms saturated the single NVMe and stalled the API server.
- CrowdSec ingests community threat intelligence and auto-bans malicious IPs at the
  Traefik edge.

### Security enforcement

- Kyverno enforces resource limits, no-privileged-containers, and no-`:latest`-tags
  across every namespace it's staged into (see `kubernetes/system/kyverno/policies.yml`
  for the current per-namespace enforcement map).
- Pod Security Standards labels enforce `baseline`/`restricted` per namespace.
- NetworkPolicy default-deny egress now covers every namespace with a meaningful
  traffic pattern, including `apps` (the last one, closed 2026-08-23) — a compromised
  pod can't freely reach arbitrary internal services or exfiltrate over an unexpected
  port.
- On this control host (not the cluster): a `PreToolUse` hook
  (`~/.claude/hooks/deny-credential-read.sh`, ADR-028) mechanically blocks any command
  that would print a credential file's raw content — SSH keys, the Ansible Vault
  password file, `~/.kube/config`, and more. Six real secret-exposure incidents this
  mission all followed the same shape (a legitimate debugging step landing on a file
  that happened to hold a live credential); this closes that shape by design rather
  than by an agent remembering a rule.

## What the operator must still do by hand

- **Merge PRs.** `gh auth` now works on this box (fixed 2026-08-23 — it was a broken
  `HOME` env var / gh CLI state issue, not a missing credential), so an agent session
  can merge routine PRs going forward. Major version bumps and anything touching a
  stateful service's data model (a Renovate major, a schema-affecting change) still
  deserve a human's read before merging, not a blind auto-merge.
- **`atlantis apply` comments** for any Terraform PR that's actually supposed to take
  effect — plan runs automatically, apply is a deliberate PR-comment trigger by design
  (never automatic, per `ADR-021`).
- **Disk wear is watched from the Proxmox host only.** The Scrutiny stack that used to
  sit in this role was removed 2026-10-03 after being confirmed never to have collected
  anything: it cannot open a guest VM's virtual disks, and the physical NVMe it needed
  to watch is on the Proxmox host (`docs/decisions/ADR-050-scrutiny-collector-cannot-see-
  virtual-disks.md`). The host's `smart_nvme_*` metrics reach Prometheus through
  `node-exporter-pve` (the `fwd_04a_srv_monitoring` router rule is imported into
  Terraform and the target is up), so `NVMeWearWarning`/`NVMeWearCritical` evaluate;
  thresholds and the current reading are in `docs/HARDWARE.md`.
- **CIS kubelet file-permission findings (4.1.3-4.1.8)** — plain `chmod`/`chown` on
  each k3s VM, no restart needed, just needs someone with real SSH access to those VMs
  (this agent's key was only ever deployed to `pve`/`rpi-srv-01`/`rpi-srv-02`/GitHub).
  Exact commands in `docs/RUNBOOK-maintenance-window-restart-batch.md`'s final section.
- **A cluster-admin/wildcard RBAC audit** (CIS 5.1.1/5.1.3) — needs dedicated review
  time to distinguish genuine need from copy-pasted-too-broad, not something to rush.
- **NFS-PVC deletion leaks a directory on `10.0.20.100` — `nfs-client` is
  `reclaimPolicy: Retain`**, so removing a PVC deletes the PVC object but leaves the
  PV behind as `Released` *and* leaves the backing
  `/nfs-data/k8s-general/<ns>/<claim>` directory in place. Four such PVs are sitting
  there now: three from the Scrutiny removal (ADR-050, one of them a duplicate left by
  an earlier 2026-08-13 incarnation of the same claim) and one unrelated
  `database/postgres-firefly-data`. Nothing is broken and nothing is serving them, but
  actually reclaiming the space needs shell access to `10.0.20.100`, which this agent
  does not have. Worth deciding deliberately whether `Retain` is still the right
  default for this cluster.
  - **A stopped duplicate LXC (VMID `9200`) shadows `ct-srv-docker-01`** — it carries
    the same hostname *and* the same MAC address (`BC:24:11:85:76:C5`, VLAN 20) as the
    real container, VMID `200`. It is a leftover clone, not a second copy of anything: it
    is `stopped`, nothing references it, and starting it would put an IP conflict on
    VLAN 20. It is also not in the nightly job's `exclude` list, so it still consumes
    backup slots (3 snapshots so far, most recent 2026-10-03). Needs a deliberate
    decision: delete it, or at minimum exclude it so it stops being backed up.
  - **Snapshots for deleted and excluded guests are never pruned, and now number 29** —
    PBS retention (`7` daily / `4` weekly) only reaches guests still present in the
    Proxmox config. Their newest snapshots are `2026-08-11` for the retired PBS LXC
    (`110`, 15 snapshots) and `2026-06-25` for the cloud-init template (`9000`, 12
    snapshots, excluded from the job since but never pruned); `9211` and `9213` each
    hold one 2026-08-21 snapshot from the abandoned recovery-attempt clones. Their
    logical size sums to roughly 300 GB, but because PBS deduplicates they account for
    far less of the 212 GB the datastore actually references — deleting them is hygiene,
    not a space reclaim. All of it is destructive and needs an explicit decision first;
    the inventory is reproducible with
    `pvesm list local-pbs --content backup | awk '{print $5}' | sort -n | uniq -c`.
  - **Watch SSD wear monthly** — real trigger conditions in `docs/HARDWARE.md`
  (warning at 80% used, replace-now at 90% or any media error). Currently 56%,
  projected to reach 90% somewhere between late September and mid-November 2026
  depending on how much of the recent rate was recovery-mission-specific load.
- ~~The `postgres-cluster` ArgoCD Application sync-loop bug~~ — **fixed 2026-08-23**:
  root-caused via CNPG's own operator logs — it deletes any PodMonitor matching its
  Cluster's own *name* on every reconcile when `monitoring.enablePodMonitor: false`,
  regardless of who created it or what labels it carries. Renamed the git-managed
  PodMonitor to `postgres-authelia-metrics` (Prometheus selects by label, unaffected
  by the object's own name) and confirmed it survives multiple CNPG reconcile cycles
  with zero further deletions.

## What the alerts mean

| Alert / signal                                                | What it means                                                                           | Urgency                                                                                                      |
| ------------------------------------------------------------- | --------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------ |
| healthchecks.io silence (dead man's switch)                   | The *entire* monitoring stack, or the cluster itself, is down — nothing else could page | Immediate — this is the last line of defense                                                                 |
| `drift-check` workflow failure (GitHub Actions, every 30 min) | Something declared in `kubernetes/system/` isn't actually live                          | Same day — re-run `kubectl apply` on the named file, or investigate why it won't apply                       |
| `terraform-drift` workflow failure (ntfy, daily)              | Live network/proxmox differs from `main` or a router firewall rule is outside Terraform | Same day: fix in code via PR (import or remove the rule), never on the router                                |
| `ExternalProbeFailed` (blackbox)                              | One of the 2 allowlisted public hostnames is unreachable from outside                   | Same day — check Cloudflare Tunnel + the backing service                                                     |
| `MinecraftExternalProbeFailed` (Discord, 4h repeat)           | Minecraft is unreachable through playit, or `mc.woitzik.dev` lost its SRV record        | Same day: check Paper and the playit agent on ct-dmz-games-01, then the Cloudflare SRV                       |
| `MinecraftTunnelFlaky` (Discord)                              | Over 15% of the status pings through playit failed in the last hour                     | Same day: `systemctl status playit` on ct-dmz-games-01, then the playit status page                          |
| `TLSCertExpiringImminent`                                     | A cert is under 3 days from expiry and cert-manager hasn't renewed it                   | Immediate — renewal should be automatic; if this fires, automatic renewal already failed                     |
| `NVMeWearWarning`/`Critical`                                  | SSD wear crossed 80%/90% (not live yet — see the firewall gap above)                    | Warning: plan a replacement. Critical: replace now                                                           |
| `ProxmoxHostHighTemp`                                         | Host CPU/NVMe temp crossed 85°C                                                         | Same day — check for a stuck process, thermal paste isn't the first suspect on a cool-running host like this |
| CrowdSec ban spike (Homepage widget / Discord)                | Real attack traffic being blocked at the edge                                           | Informational unless the volume itself is unusual for this network                                           |
| Weekly Discord report                                         | Routine health summary                                                                  | Not an alert — read it, don't panic about it                                                                 |
| `r2-usage-guard` pause                                        | Offsite backup approaching R2's free-tier cap, paused itself rather than risk a bill    | Informational — offsite backup resumes automatically once usage drops (rolling window)                       |
| Renovate PR opened                                            | A dependency has a new version                                                          | Not urgent — review on the normal cadence below, not same-day                                                |

## Rhythm

### Monthly

- Review the `monthly-restore-test` CronJob's actual result, not just that it ran —
  confirm the restored data was real and complete, not just "exit 0."
- **Automated 2026-08-26**: SSD wear is now checked automatically — the
  `ssd_wear_check` Ansible role (`ansible/roles/ssd_wear_check/`) runs a systemd timer
  on `pve-mgmt-01` on the 1st of the month, reads `smartctl` directly (independent of
  the Prometheus pipeline), checks against the replacement trigger,
  and posts a summary with a rate-based projected-date estimate to Discord every run.
  Still worth a human glance at the Discord post, not a blind trust-and-ignore.
- Clear the Renovate PR backlog — merge what's safe, investigate anything held back
  (a major version, a stateful-service bump) rather than letting it silently age.

### Quarterly

- **A real DR game day.** Not a read-through of `DISASTER-RECOVERY.md` — actually
  restore something (a PVC, a VM from PBS, a CNPG cluster from WAL-G) to a scratch
  target and confirm the procedure still matches reality. The 2026-08-13 rebuild
  proved the full procedure once under real pressure; a quarterly partial exercise is
  what keeps it trustworthy between real incidents. Partly automated: the `dr-game-day`
  CronJob (`kubernetes/system/monitoring/dr-game-day.yml`, #576) runs at 10:00 UTC on
  the 1st of January, April, July and October, deletes the stateless `homepage` pod and
  times its recovery, and `monthly-restore-test` restores a Velero backup into a scratch
  namespace every month. Restoring a stateful service, a VM from PBS or a CNPG cluster
  stays a manual exercise, because an unattended job must not take down real data.
- **Automated 2026-08-26**: dependency/CVE review beyond Renovate's own PRs is now a
  scheduled quarterly job — `dependency-cve-review.timer`/`.service` on
  `ct-srv-claude-agent` (this agent's own host, deliberately not committed to this
  repo as an Ansible role or GitHub Actions workflow — it needs SSH access to
  `pve`/`rpi-srv-01`/`rpi-srv-02` that only this host holds, and a GitHub Actions
  repository-secret write for Discord was denied by Claude Code's own auto-mode
  classifier, so ntfy is used instead, same as this repo's own `drift-check.yml`
  already does for the same reason. See `ADR-032` for the precedent on why this
  particular host's own automation is out-of-IaC by design). Checks Terraform
  provider pins (all 4 stacks) against the latest stable release on the public
  registry, the 3 pinned Ansible collections against Galaxy, and pending `apt`
  upgrades on all 3 real hosts — a review surfacing what's worth a look, not a real
  CVE-database match. First real run (2026-08-26) found genuine drift worth noting:
  `hashicorp/aws` is a full major version behind (5.100.0 pinned vs 6.62.0 latest)
  and both `community.general` and `community.docker` Ansible collections are a
  major version behind their installed versions.
  **Stopped 2026-11-29:** `ct-srv-claude-agent` (CT 100) is shut down with
  `onboot: 0` at the owner's request (its agents were retired, and it wrote about
  20 GB/day to the boot NVMe), so this timer no longer runs. The quarterly review is
  manual until it is rebuilt somewhere else. The CT is not in Terraform; it stays in
  the nightly vzdump job (a stopped CT backs up in stop mode) and no alert or monitor
  probes it.
- **Re-read this document and `docs/ROADMAP.md`'s open items** — confirm the "what
  still needs a human" list above hasn't quietly grown stale in either direction (an
  item fixed and not removed, or a new gap that opened and was never added).

## What ends here

This document is what "recovery mode" was building toward: a cluster that
self-heals its declared state, backs itself up on a real tested rhythm, alerts on its
own silence, and has a documented, previously-executed path back from nothing. The
work from here is steady-state operation — the monthly/quarterly rhythm above, plus
whatever real feature or hardening work comes up — not disaster recovery.
