# Backup Strategy: 3-2-1 Rule

The homelab follows the 3-2-1 rule: 3 copies of data, on 2 different media, with 1 copy offsite. All *local* backups are fully automated, and **the Cloudflare R2 offsite leg (Stage 1b) is active**. Stage 3 (Google Drive) remains deliberately disabled due to insufficient Drive storage. Both are documented below with their current real status, not the originally-intended one.

## Stage 1 — Kubernetes Workloads (Velero)

**What:** All persistent volumes and namespace resources in the k3s cluster.

- **Tool:** Velero (with `defaultVolumesToFsBackup: true` — backs up actual PVC data via
  Kopia, not just k8s manifests. `nfs-client` storage class has no CSI snapshotter, so
  this filesystem-level backup is the *only* way PVC data gets captured.)
- **Backend:** Garage S3 (`s3.woitzik.dev`, bucket: `velero`)
- **Schedule:** Daily at 05:00 UTC (`0 5 * * *` in `kubernetes/system/velero/schedule.yml`), TTL 7 days (`ttl: 168h0m0s`)
- **Scope:** All namespaces except `kube-system`/`kube-public`/`kube-node-lease` (`includedNamespaces: ["*"]` with those 3 excluded) -- not just `apps`/`database`/`monitoring` as previously stated here
- **Recovery:** `velero restore create --from-backup <name>`

> **Incident note (2026-06-19):** `defaultVolumesToFsBackup` was missing from the schedule
> for an unknown period. Backups completed "successfully" the entire time but only
> contained Kubernetes object manifests — none of the actual data in Postgres, Vaultwarden,
> Paperless, or Nextcloud volumes. Always verify a backup with
> `velero backup describe <name> --details | grep -A5 "Pod Volume Backups"` after touching
> the schedule — a `<none included>` here means the backup is decorative.

## Stage 1b — Offsite (Cloudflare R2)

**What:** Critical namespaces only (`apps`, `vault`, `database`, `argocd`) — large volumes
(media, Prometheus/Loki/Garage data) opted out via `backup.velero.io/backup-volumes-excludes`
pod annotations, emptyDirs skipped by a Velero volume policy, and Postgres carried as
`pg_dump` archives instead of raw data directories (ADR-075).

- **Tool:** Velero, second `BackupStorageLocation` (`r2-offsite`)
- **Schedule:** Daily at 04:00 UTC (`0 4 * * *` in `offsite-schedule.yml`), TTL 3 days
- **Status:** Active. Credentials provisioned (`velero-r2-credentials`), `r2-offsite` BSL
  `Available`, `daily-offsite` completing. Retention is budget-bound: `r2-usage-guard`
  pauses the schedule near the R2 free-tier cap, so the window is deliberately short
  (see ADR-062).

## Stage 2 — VM/LXC Snapshots (PBS)

**What:** All Proxmox VMs and LXC containers (full disk images), except the cloud-init template VM `9000` (`debian-13-cloudinit-template`), which is excluded as it holds no unique state.

- **Tool:** Proxmox Backup Server, host-native on `pve-mgmt-01` (10.0.10.10, `proxmox-backup-proxy.service`) -- it used to be the `ct-mgmt-pbs-01` LXC, which no longer exists
- **Storage:** ZFS dataset `archive` on `/dev/sda` (1.82 TB disk, ZFS pool `archive`), mounted at `/mnt/pbs-storage`
- **Retention:** 7 daily / 4 weekly snapshots. Pruning only reaches guests present in the Proxmox config, so snapshots for deleted guests — and for guests added to the job's `exclude` list — are never pruned and accumulate indefinitely. Tracked in `docs/STEADY-STATE.md`.
- **Schedule:** Daily at 03:00 host time, Europe/Berlin (`nightly-backup` in `/etc/pve/jobs.cfg`, `*-*-* 03:00:00`; block-level deduplication, only changed chunks stored)
- **Recovery:** Restore directly from PBS in the Proxmox web UI

## Stage 3 — Offsite Cloud (rclone → Google Drive) · **deliberately disabled**

**What:** PBS datastore synced to Google Drive for offsite copy.

- **Status: intentionally off.** Disabled because the destination Google Drive account
  doesn't have enough free space for the PBS datastore. Config/script stay deployed
  (harmless), the schedule itself is deliberately `state: absent` in
  `ansible/roles/pbs/tasks/main.yml`. The R2 leg (Stage 1b) is the only active offsite
  copy, and it covers the `apps`, `vault`, `database` and `argocd` namespaces, not the
  PBS datastore, so VM and LXC backups have no offsite copy.
- **Tool:** rclone
- **Schedule (when re-enabled):** Daily at 04:00 (`rclone sync`)
- **Destination:** `gdrive:Backup-Homelab/PBS`
- **Encryption:** Client-side encrypted by PBS before upload; unreadable without PBS encryption key
- **Known issue, separate from the quota problem — re-enabling this needs solving it
  too:** even during the period the cron job ran, before the quota ran out, it nearly
  always failed anyway. Root cause: Google Drive's API throttles hard on PBS's chunked
  storage format (tens of thousands of small files) — a manual test sync showed
  ~1.6 KiB/s and a ~12-week ETA for the initial full sync. This isn't a config bug,
  it's a fundamental mismatch between Drive's API and this data shape. Needs a decision
  (long unattended initial sync, pre-bundling chunks, or a different offsite target)
  before this stage can be considered actually working.

## Disaster Recovery

Full rebuild and per-service restore procedures live in
[`DISASTER-RECOVERY.md`](../DISASTER-RECOVERY.md) at the repo root — covering Proxmox
rebuild, k3s bootstrap, ArgoCD bootstrap, Vault init/unseal, ExternalSecrets sync, and
Velero restore in detail. This page only covers backup *mechanics* (what's backed up,
where, how often); the other doc covers *recovery* (what to run, in what order).

Quick reference for the two most common cases:

- **Full cluster loss (VMs gone):** Proxmox rebuild → restore VMs/LXCs from PBS → k3s
  bootstrap (not automatic — see `DISASTER-RECOVERY.md` Tier 2) → ArgoCD bootstrap → Vault
  init/unseal → Velero restore.
- **Kubernetes data loss only (cluster intact):**
  `velero restore create --from-backup <name> --include-namespaces apps`
