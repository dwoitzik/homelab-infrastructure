# Operating Model

The target steady state for this homelab: it should run for weeks without anyone
touching it, and when something does need attention, it should say so in Discord
rather than being discovered by a user noticing a service is broken. This document is
the contract — what's supposed to auto-update, what's supposed to alert, what's
supposed to self-heal, and what's deliberately left manual because automating it would
be riskier than the manual step. This document is the target; actual verified status
against it is tracked separately.

## What auto-updates

Renovate (`renovate.json`), scheduled every 2 hours (`kubernetes/apps/renovate/`):

- **Auto-merges** (patch/minor/digest only, after CI-green + a 3-day soak): stateless
  kubernetes-managed images, CI GitHub Actions, dev tooling (pre-commit hooks,
  Terraform providers).
- **PR-only, always** (every update type including patch/minor, not just major): a
  named list of stateful/critical services — databases, Vault, Authelia, Garage,
  Vaultwarden, and apps whose upgrades need a manual data migration (Nextcloud,
  Paperless, Immich, Gitea) or whose breakage silently takes out backups (Velero's own
  plugin).
- **PR-only, always**: every major-version bump, any package, regardless of tier.

Terraform is **not** auto-applied by Renovate or anything else — every Terraform
change, dependency bump or otherwise, goes through a PR and the comment-triggered
plan/apply workflows (`atlantis apply -d <stack>` comment plus the `terraform-apply`
Environment approval, ADR-021). This is deliberate: Terraform changes physical/VM
state on a single-point-of-failure host (`mini`), and that always gets a human in the
loop.

## What alerts, and where

Prometheus + Alertmanager → Discord (`kubernetes/system/monitoring/`), plus ArgoCD's
own notifications-controller → the same Discord channel via a separate path
(`kubernetes/system/argocd/argocd-notifications-cm.yml`) for app-state events that
Prometheus can't currently see — ArgoCD's own metrics port isn't reachable in this
cluster, so this separate path was necessary.

Routed to Discord today:

- Everything `severity: critical` (Proxmox/RPi host temp, control-plane down, storage
  >93% full, Postgres-alert critical tier, the four certificate alerts
  `CertManagerCertNotReady`, `CertManagerRenewalOverdue`, `TLSCertExpiringImminent` and
  `K3sCertificateExpiringSoon`, `VeleroBackupFailed`, `NVMeWearCritical`).
- Explicitly named warnings that matter at steady state, listed in
  `kubernetes/system/monitoring/alertmanager-config.yml`: `KubeNodeNotReady`,
  `CertManagerCertExpirySoon`, `VeleroBackupPartialFailure`, the Proxmox
  storage-capacity alerts, failed Velero CronJobs, failed systemd units, and the
  stale-metric alerts (ZFS, PBS verify, SMART, LXC memory and others).
  `KubePodCrashLooping` and `KubeJobFailed` were dropped from Discord in #575; they
  stay visible in Alertmanager.
- ArgoCD `on-health-degraded` and `on-sync-failed` for every Application, via ArgoCD's
  own default subscription, no per-app annotation needed. `on-sync-status-unknown`
  was dropped in #575 (transient refresh state, fired for dozens of apps at once).

Deliberately **not** routed: routine `severity: warning` noise
(`KubeMemoryQuotaOvercommit` and similar) that would make Discord noisy without being
actionable at steady state.

See `docs/STEADY-STATE-RUNBOOK.md` for what to actually do when each of these fires.

## What self-heals

- **ArgoCD**: `syncPolicy.automated.selfHeal: true` on every Application (61 live on
  2026-12-10) — a merged manifest change deploys itself, and manual `kubectl` drift on
  anything ArgoCD tracks gets reverted automatically. Treat every merge to `main` as a deploy.
- **Docker containers** (media stack, Minecraft, AdGuard/unbound, etc.):
  `restart: unless-stopped` — crashes and host reboots self-recover the process, not
  the data.
- **Media acquisition** (`ansible/roles/media_acquisition/`): Docker healthchecks + an
  `autoheal` sidecar force-restart anything Docker marks unhealthy; a queue watchdog
  cron clears stuck Sonarr/Radarr queue items every 10 minutes.
- **Kyverno** enforces: its three `ValidatingPolicy` resources
  (`kubernetes/system/kyverno/policies.yml`: resource limits, no `latest` tag, no
  privileged containers) use `validationActions: [Deny]` and reject non-compliant
  admissions in the namespaces they select (`apps`, `database`, `security`, and for
  privileged containers also `monitoring` and `external-secrets`). They fail open
  (`failurePolicy: Ignore`), so a Kyverno outage does not block deploys, and they do
  not auto-remediate; the CronJob in
  `kubernetes/system/monitoring/kyverno-policy-drift-check.yml` checks pods that were
  already running.

## What stays manual, on purpose

- **Terraform apply** — always through the PR-comment workflow (`atlantis apply -d <stack>`)
  behind the `terraform-apply` Environment approval (ADR-021).
  Never auto-applied, regardless of what changed.
- **Stateful/critical service bumps** (Renovate PR-only tier above) — always reviewed
  before merge, because the failure mode for these is data loss or a full auth outage,
  not "reroll the pod."
- **Snapshots before any state-affecting change** — Proxmox VM/CT snapshot or a Velero
  PV snapshot, taken by a human before applying anything that touches running state.
  Not automated, because the judgment of "is this change state-affecting" doesn't
  belong to a script.
- **Velero restore** — running, and tested successfully at least once (a full namespace
  restore, cross-checked against live data), but not yet exercised across every
  service. A backup schedule that's only partly restore-tested is still closer to a
  hope than a guarantee for the untested services. Extending this coverage is a manual,
  deliberate DR-drill task, not something to automate blindly.
- **Full cluster rebuild from bare metal** — documented in `DISASTER-RECOVERY.md`, not
  automated. `mini` is a single point of failure by hardware design; the target is fast,
  well-documented *recovery*, not zero-touch *failover*, because true HA isn't achievable
  on this hardware.

## Non-goals

- **Zero-downtime HA.** Not achievable with one physical host. Not attempted.
- **Fully unattended major-version upgrades** for stateful services. These have
  repeatedly needed a human judgment call mid-migration (a Postgres major bump's
  mount-point gotcha, a capability-drop regression on another service) — automating
  past that would trade a 10-minute manual step for a much longer unattended-failure
  cleanup.
- **Alerting on everything.** Deliberately tuned to steady-state-relevant signals, not
  every possible Prometheus rule — an alert nobody acts on trains people to ignore
  Discord.
