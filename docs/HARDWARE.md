# Hardware — constraints that shape this architecture

This document exists so a future agent (or a future David) doesn't reintroduce a fix
for a problem this hardware doesn't have, or a regression for one it does.

## Inventory

| Node                             | Role                                                                                      | Spec                                                                                                                                                                         |
| -------------------------------- | ----------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `pve-mgmt-01`                    | Proxmox host, sole physical compute node                                                  | Single box — everything else (VMs, LXCs) runs on it                                                                                                                          |
| `vm-srv-k3s-11`                  | k3s control-plane (sole server)                                                           | VM, boot disk on `local-lvm`                                                                                                                                                 |
| `vm-srv-k3s-12`, `vm-srv-k3s-13` | k3s workers                                                                               | VMs, same storage                                                                                                                                                            |
| `rpi-srv-01`, `rpi-srv-02`       | DNS/edge (AdGuard + Unbound, VRRP-paired via keepalived)                                  | RPi 4B; `rpi-srv-01` boots from SD, `rpi-srv-02` from its USB SSD with the SD card as fallback                                                                               |
| Boot/VM-image storage            | `local-lvm` (LVM-thin, VG `pve`)                                                          | **DRAM-less consumer NVMe.** No onboard write cache — every sustained write burst hits raw flash directly.                                                                   |
| Bulk/archive storage             | `media`/`archive` ZFS pool                                                                | HDD-backed, ample capacity, slow — used deliberately for anything that doesn't need low latency (PBS backups, staging large restores)                                        |
| Immich photo library             | USB-attached storage, NFS-exported                                                        | Untouched by k3s cluster lifecycle — physically independent                                                                                                                  |
| SABnzbd scratch                  | ZFS dataset `archive/sab-incomplete` on the archive HDD, mounted at `/mnt/sab-incomplete` | Transient incomplete-download space, bind-mounted into the media LXC; off the boot NVMe and off RAM. Was a 20 GB host tmpfs (ADR-066) until ADR-073 moved it back to the HDD |

### USB topology on `pve-mgmt-01`

The archive HDD and the Immich stick both hang off the same host, and **which
USB port they occupy is load-bearing** — a USB-2 port caps either at ~40 MB/s:

| Device                                                    | Uses                        | Port               | Consequence                                                |
| --------------------------------------------------------- | --------------------------- | ------------------ | ---------------------------------------------------------- |
| Seagate Expansion 2 TB (`archive` pool, `sda`)            | PBS backups + large staging | **USB-3** (5 Gbps) | ~60 MB/s read; on USB-2 it fell to ~3–13 MB/s              |
| SanDisk Ultra Fit 512 GB (`sdb1` → `/mnt/pve/usb-immich`) | Immich photo library        | USB-2              | Fine for photo I/O; the archive HDD must not be moved here |

If the archive HDD is ever re-cabled, put it back on a USB-3 port.

### The `archive` pool is one USB disk with no redundancy

`archive` is a single-vdev ZFS pool on the Seagate Expansion 2 TB (`sda`). It holds
three things that matter:

- the PBS datastore `Local-Backups` (`/mnt/pbs-storage`), i.e. every VM/LXC backup;
- `garage-data`, the S3 backend for CNPG base backups and WAL, Velero and Loki;
- `/mnt/media` (~1 TB of Jellyfin media).

ZFS checksums every block, so it detects corruption on this disk, but with one copy it
cannot repair any of it: a bad block is a permanent error in whatever file owns it. That
happened once already: a single checksum error inside one PBS chunk made one vm/211
snapshot unrestorable (caught by the weekly PBS verify and the ZFS error log). A failed
disk or USB bridge takes all three datasets at once. The PBS datastore has no offsite
copy (the Google Drive sync is disabled, REL-051), so VM/LXC backups go with it; only
Velero's `daily-offsite` backups and the `pg_dump` archives in R2 leave the host.

What is in place: `pve_zfs_health` exports pool state, read/write/checksum error
counters, permanent data errors and scrub age (`storage.zfs` alerts page on any new
error or data loss); a monthly scrub runs on the second Wednesday 09:00, outside the
02:00 GC, 03:00 backup and Sunday 06:30 verify windows; PBS verifies every snapshot
weekly. SMART is not available: the enclosure's bridge (USB ID `0bc2:2039`, `uas`
driver) rejects ATA pass-through for every `smartctl -d` type (`sat`, `sat,12`,
`sat,16`, `usbjmicron`, `usbsunplus`, `usbcypress`, `usbprolific`, `-T permissive`),
so reallocated or pending sectors are invisible until ZFS sees a bad read. Binding the
device to `usb-storage` instead of `uas` (`usb-storage.quirks=0bc2:2039:u`) sometimes
enables pass-through on Seagate bridges, but needs a reboot or a re-plug of the disk
that holds the pool, so it has not been tried.

Mitigation to buy: a second disk of at least 2 TB, attached as a mirror
(`zpool attach archive sda <new-disk>`). That turns detected corruption into
self-healed corruption and survives one disk failure. A bare SATA disk in a
SMART-capable USB enclosure (or an internal SATA/NVMe slot if the host has one free) is
preferable to another sealed Expansion drive, so the mirror half has working SMART. A
mirror is not a backup: an offsite copy of the PBS datastore is still the real answer
for losing the host.

## The hard constraint: the boot NVMe is DRAM-less

This is the single fact that shapes the most architecture decisions in this repo. A
DRAM-less SSD has no onboard cache to absorb write bursts or buffer the FTL's mapping
table — every write, including small/random ones, goes essentially straight to flash.
Sustained high write-amplification workloads on this specific drive cause real,
measured degradation (45% wear, 26.9TB lifetime writes as of the 2026-08-13 recovery's
own SMART check) and, at worst, host-level I/O stalls severe enough to cause application
crash loops.

**What this ruled out:**

- **etcd as the k3s datastore.** etcd's own fsync-heavy write pattern (a `fdatasync` on
  every raft commit) is close to a worst-case workload for this drive. This is why the
  cluster runs a single k3s server with the embedded SQLite datastore instead — see
  `docs/decisions/ADR-015-k3s-datastore-sqlite.md` for the full reasoning and the real
  incident history (REL-012c and others) that established this empirically, not just in
  theory.
- **ZFS for the boot/VM-image pool.** ZFS's copy-on-write model and its own write
  amplification (especially under `zvol`-backed VM disks) compounded the problem rather
  than helping it. Replaced with LVM-thin (`local-lvm`), a lighter-weight fit for this
  specific constraint — no copy-on-write overhead, simpler write path.
- **Longhorn for k8s storage.** Its own replication traffic is additional sustained
  write load this drive can't absorb well, on top of being architecturally redundant on
  an effectively single-host topology anyway. Storage classes are `local-path`
  (node-pinned, for small/latency-sensitive state), `nfs-client` (shared/larger state,
  served by the NFS server LXC from an LV on this same NVMe) and `nfs-hdd` (static PVs
  on the archive HDD for monitoring state, ADR-089).

**What's still allowed on this drive, deliberately:** SQLite-backed application state
(Vaultwarden, Headscale, Garage metadata, Mealie, Open WebUI) — these have
a much lighter write pattern than etcd or ZFS's own metadata overhead, and moving them
elsewhere wasn't justified by any measured problem. Uptime Kuma was on this list
until it was measured at 3 GB/day; it moved to an archive-HDD zvol (ADR-089).

**Deliberate exception to "no stateful PVs on USB storage":** Prometheus's TSDB, Loki's
local state and Uptime Kuma's SQLite live on the archive HDD (ADR-089). Monitoring data
is the one class whose loss affects no service, so NVMe wear outweighs HDD latency and
the single-disk risk there. Everything else stays where it was.

## SSD wear tracking and replacement trigger

The boot/VM-image NVMe (`/dev/nvme0n1` on `pve-mgmt-01`) is an unbranded "AirDisk
512GB SSD" — not a known enterprise or major-consumer brand, worth naming explicitly
since it shapes how much to trust the endurance rating this projection depends on.

Two real SMART data points, nine days apart:

| Date                            | `percentage_used` | Lifetime writes            | Power-on hours          |
| ------------------------------- | ----------------- | -------------------------- | ----------------------- |
| 2026-08-13                      | 45%               | 26.9 TB                    | (not recorded that day) |
| 2026-08-22 (morning)            | 56%               | 36.6 TB                    | 2,344                   |
| 2026-08-22 (night, re-measured) | 56%               | 36.6 TB (71,527,289 units) | 2,350                   |

That's **11 percentage points of wear and ~9.7TB written in 9 days** — a recent
observed rate of ~1.22%/day. The drive's full-life average (56% over 2,344 power-on
hours, ~98 days) works out to a slower ~0.57%/day. The two disagree by more than 2x,
and both are honest numbers from the same drive — the recent window overlaps almost
entirely with this repo's active disaster-recovery work (backup-chain rebuilds, LMDB
migration, repeated restore tests, today's own load incident), which is not
representative of ordinary steady-state homelab usage. The lifetime average dilutes
that same burst across the drive's whole history, which is *also* not a clean
steady-state number since a meaningful fraction of that history is this same recovery
mission.

**Projection, both bounds stated rather than false-precision averaged**: at the
lifetime-average rate, `percentage_used` reaches 90% around **2026-11-14** (~11
weeks out); at the recent 9-day rate, around **2026-09-19** (~4 weeks out). Reality
is most likely somewhere between these once the recovery work itself tapers off, but
neither bound is "someday" — even the slower one is under three months.

**Replacement trigger.** The original rule was "replace now at `percentage_used >= 90`
or `available_spare < 10` or any media error". In #1392 the owner kept the drive past
90 % instead: `percentage_used` is the controller's endurance estimate, and the real
wear-out signals are spare blocks being consumed and media errors. The thresholds now
in code:

- **Warning** (`NVMeWearWarning`): `percentage_used >= 80` OR `available_spare < 50`.
- **Replace now** (`NVMeWearCritical`): `available_spare < 90` OR
  `percentage_used >= 120`; `NVMeUnhealthy` covers a failed SMART self-assessment other
  than the accepted wear bit. The monthly `ssd_wear_check` uses the same numbers
  (`ansible/roles/ssd_wear_check/defaults/main.yml`, any media error is critical there).
  The drive backs every k3s VM and every LXC with no separate physical fallback (see
  Topology reality below).
- The rules live in `kubernetes/system/monitoring/hardware-temp-alerts.yml` and read
  `smart_nvme_percentage_used`/`smart_nvme_available_spare_percent` from
  `node-exporter-pve`. That target is up and `NVMeWearWarning` fires (on 2026-12-10:
  91 % used, 100 % spare).

As of this writing (2026-08-22, re-measured same night after a host hang and hard
power-cycle -- see below): 56% used, 0 media errors, 100% available spare -- not in
warning range yet, but the trend above means this deserves checking again within
weeks, not months, especially once real historical Prometheus data (rather than
manual snapshots) makes the actual current rate visible instead of having to bound
it between two very different estimates.

**Re-measurement, same night, post-hard-reboot**: `percentage_used` is unchanged at
the 1%-resolution the counter reports (56%), and the raw `Data Units Written` moved
from 70,667,597 to 71,527,289 (+859,692 units, ~440 GB) over the ~12 hours between
this morning's pipeline-build reading and this one -- driven by today's own incident
and recovery work (a host hang, hard power-cycle, Kyverno/trivy-operator load
incident, extensive GitOps reconciliation), not representative of steady-state daily
usage, so not folded into the projection above as a new rate estimate. The
projection dates (~2026-09-19 recent-rate / ~2026-11-14 lifetime-rate) stand
unchanged -- meaningfully updating them needs either several more days of *settled*
operation, or the real Prometheus time series once it's reachable (see below).

The hard power-cycle itself is the more interesting thing to have checked: unclean
shutdowns are harder on flash than clean ones, and this drive backs the entire host
with no fallback. `smartctl -a` post-reboot shows `Critical Warning: 0x00`, `Media
and Data Integrity Errors: 0`, `Error Information Log Entries: 0` -- genuinely
healthy, no damage found. Two lifetime counters worth tracking going forward now
that they've been read for the first time: `Power Cycles: 182` and
`Unsafe Shutdowns: 71` (both cumulative across this drive's whole life on this host,
not just tonight -- no prior baseline to diff against, but a real reliability signal
given this host's documented history of freezes, see ADR-023). A brief NVMe I/O
timeout/abort burst was logged in `dmesg` 6 minutes after tonight's boot completed
(23:05:31-23:06:13, all `Abort status: 0x0`, i.e. cleanly recovered) -- the same
post-reboot reconciliation-storm pattern REL-012c already exists to dampen for
trivy-operator specifically; this instance resolved on its own within ~5 minutes
with zero resulting errors, not chased further.

**Metrics path (resolved)**: `node-exporter-pve` (`10.0.10.10:9100`) was long shown as
`down`, blamed on the `fwd_04a_srv_monitoring` MikroTik rule missing from Terraform
state. That rule is now imported (`terraform/stacks/network/imports.tf`) and the target
is up, so the `smart_nvme_*` metrics reach Prometheus and the wear alerts evaluate.

### Write-rate reduction (operator decision: not replacing the drive)

Given the projection above, the operator decided to keep this drive rather than
replace it, and asked for every reasonable lever to reduce the ongoing *write rate*
to stretch the timeline. `percentage_used` cannot be reduced (it's a lifetime
counter), so this section is entirely about slowing how fast it climbs.

**Applied:**

- **`vm.swappiness` lowered from 10 to 5** (`ansible/roles/pve_power`). Found live
  6.6GiB of the host's 8GiB swap in active use (`vmstat` si/so columns showing
  ongoing swap-in/out, not just historically-allocated-and-idle) -- every swapped
  page is a write to this same NVMe. Not dropped to the more aggressive "1" some
  tuning guides suggest: this host has real, documented history of memory pressure
  under load, and over-tuning swappiness trades swap I/O for OOM-kill risk, a worse
  trade on a host that showed real fragility earlier the same day this change was
  made. Doesn't evict what's already in swap, only slows the rate of new pages being
  pushed out — the reduction shows up gradually, not immediately.
- **`trivy-operator` concurrency lowered from 3 to 1** (`OPERATOR_CONCURRENT_
  SCAN_JOBS_LIMIT`), applied while the operator is already paused (see ADR-023's
  2026-08-22 update). Researched whether trivy-operator supports batched/scheduled
  scanning instead of its default event-triggered model — it doesn't; periodic
  rescanning is an open, unimplemented upstream feature request
  ([aquasecurity/trivy-operator#1696](https://github.com/aquasecurity/trivy-operator/issues/1696),
  [#744](https://github.com/aquasecurity/trivy-operator/issues/744)), not a config
  option in the deployed version. Concurrency is the lever actually available:
  serializing scan jobs doesn't reduce total bytes written, but spreads the same
  work over more wall-clock time instead of bursting several concurrent image-layer
  extractions at once — which is specifically what pegged NVMe queue depth during
  the 2026-08-22 incident.

**Correction:** Loki's and Prometheus's storage is on the `nfs-client` storage class,
and that class lives on CT220's `/nfs-data` volume, an LV in `local-lvm` (the NVMe
thin pool), not on the HDD. Their writes therefore do count toward this drive's wear.
Loki's chunk flushing was made coarser (fewer, larger chunks) and Prometheus no longer
stores the control-plane series duplicated by the kubelet scrape; retention stays at
30 days.

**Investigated, deliberately not changed:**

- **Container log rotation** (kubelet `--container-log-max-size`/`--container-log-
  max-files`): using k3s/containerd defaults (10Mi/5 files), no override found, no
  obviously-misconfigured verbose logging found across the repo's manifests either.
  Tuning this further needs a kubelet restart on the control-plane node — the same
  risk class as the still-blocked egress-selector-mode restart (real bugs already
  documented in the vendored k3s-ansible role for incremental changes to a running
  host). Not worth that risk for a marginal gain on already-reasonable defaults.
- **ArgoCD reconciliation interval** (`timeout.reconciliation: 300s`): reviewed —
  this drives apiserver LIST/diff overhead (CPU/network), not NVMe writes directly;
  only *actually correcting* drift generates a write, and that write comes from
  whatever's being corrected, not from the reconciliation check itself. Low expected
  payoff for this specific goal against a real loss of drift-detection responsiveness
  — not changed.
- **vzdump (nightly backup) frequency**: backups write to `local-pbs`
  (PBS, on the separate HDD `archive` pool per this doc's Inventory table above),
  not this NVMe — the wear-relevant cost is read I/O plus LVM-thin snapshot
  copy-on-write amplification for any VM writes that happen *during* the backup
  window, not the backup's own write destination. Reducing backup frequency would
  reduce that COW-amplification window, but at a direct RPO cost — and this entire
  recovery mission has been built around proving the backup chain trustworthy.
  Deliberately not touched without the operator's own explicit sign-off; flagging
  the tradeoff here rather than either making the call unilaterally or silently
  skipping it.
- **ZFS ARC/dirty-data tuning**: already extensively tuned from a prior incident
  (`arc_max`, `prefetch_disable`, `dirty_data_max`, `txg_timeout`,
  `zfs_vdev_async_write_max_active` — see `ansible/roles/pve_power/defaults/
  main.yml`). No further headroom identified without diminishing returns.

### Write-rate reduction, second pass (2026-11-29, 88% used)

SMART over the 21 days before this pass: 81% to 88% for 3.6 TB written, about
0.52 TB per percentage point and 0.33 points per day. Host writes averaged
178 GB/day over 7 days (`node_disk_written_bytes_total` from node-exporter-pve).

**Method.** `scripts/nvme-write-sample.sh` (per device-mapper LV on the host,
plus kine rows per key) for before/after windows; `/proc/<pid>/io` write_bytes
inside the guests; cgroup `io.stat` per container on the host for LXC Docker
workloads; Prometheus `rate(...[24h|7d])` for the long averages. Short windows
are noisy (bursty writers), so every number below names its window.

**Where it went (7-day average, GB/day):** k3s server VM root 45 (kine 33,
Garage metadata runs on its own disk), media-acq CT 34 (NZBHydra2's H2 file
30), claude-agent CT 19, Garage metadata disk 13, worker VMs 15 + 11,
NFS server data LV 11 (Prometheus, Loki WAL, app DBs), games CT 6, swap 5,
host root 4.

**Changed (one PR each):**

| Change                                                                 | Measured effect                                                                   |
| ---------------------------------------------------------------------- | --------------------------------------------------------------------------------- |
| CNPG `spec.primaryLease` 60/40/15 s (#1369), clusters restarted        | 5 Leases from 28.9k to 5.8k writes/day each                                       |
| CNPG operator and barman plugin without leader election (#1370, #1374) | 2 Leases from 28.9k/day each to 0                                                 |
| Velero `--backup-sync-period=1h` (#1371)                               | 2 BSL status patches/min to 2/h                                                   |
| Loki `chunk_idle_period: 2h`, `compaction_interval: 1h` (#1372)        | Loki PutObject about 3.1k to about 1.6k/day (first hour)                          |
| Firefly III cron daily (#1373)                                         | 288 Jobs/Pods per day to 1                                                        |
| NZBHydra2 H2 `WRITE_DELAY=20000`, `RETENTION_TIME=45000` (#1375)       | about 145 MB to about 49 MB per search; 29.7 to 9.0 GB/day (47 min after restart) |
| Six unused apiserver histogram families dropped (#1376)                | about 24k of 170k Prometheus head series                                          |
| `LogLevelMax=notice` on the 30 s LXC memory metrics unit (#1377)       | 348 host journal lines/h to 0                                                     |
| postfix alias map rebuilt (#1378)                                      | 91 deferred cron mails no longer retried and logged                               |

kine rows: 422k/day before (10-minute sample), 160k/day after (20 minutes).
k3s server write_bytes: 32.5 GB/day before, 17.9 and 15.6 GB/day in two windows
after. `vm-211-disk-0` on the host: 45 GB/day (7 days) before, 30 to 33 GB/day
in the after windows.

**Projection.** Short windows swing by tens of GB/day (Hydra searches, the
claude-agent updater, Garage bursts at backup time), so the honest estimate is
by source: about 15 GB/day less from kine, about 20 less from NZBHydra2, a few
from Loki/Garage and the rest, so roughly 140 GB/day instead of 178. At the
measured 0.52 TB per point, the 12 points left to 100% are about 6.2 TB: about
35 days at the old rate, about 44 days at 140 GB/day, about 51 days if the
claude-agent updater loop below is also fixed. Re-check with
`rate(node_disk_written_bytes_total{device="nvme0n1"}[7d])` a week after this
pass. `percentage_used` passing 100 is a rated-endurance mark, not a hard
failure point, but this drive is unbranded and the replacement trigger above
still applies.

**Investigated, deliberately not changed:**

- **ArgoCD "APPLY" churn.** The 20k APPLY requests/day are `dry_run="All"`
  (server-side diff), which never reach the datastore. ArgoCD Application status
  patches were under 300 kine rows/day per app. Nothing to fix.
- **Velero Schedule PATCHes every minute.** No-op patches; they produce no kine rows.
- **kine/SQLite DSN tuning** (`_synchronous=NORMAL` etc.). It would not reduce bytes
  written (WAL frames are the same), only fsync count, and it trades the last
  commits on power loss on a host with a documented history of hard resets. kine
  does not document it as supported. Not worth risking the datastore.
- **CNPG `checkpoint_timeout`/`max_wal_size`.** `pg_stat_checkpointer` shows about
  15 MB/day of checkpoint buffer writes per cluster. The roughly 0.9 GB/day per
  busy cluster comes from `archive_timeout: 30min`: a forced WAL switch writes out
  the rest of the 16 MB segment (48/day). Raising it would cut about 1.3 GB/day
  in total but stretch the archive RPO exactly while this disk is the likely thing
  to fail; kept at 30 min. Segments are recycled, so `wal_init_zero` changes nothing.
- **journald `Storage=volatile` in the k3s VMs** (done in the third pass below, after
  shipping the journals to Loki). Node journals were not shipped to
  Loki, so volatile storage would have lost the logs needed after a crash. About 60% of
  k3s's journal lines on vm-srv-k3s-11 are one repeating `Failed to watch
  *v1.PartialObjectMetadata ... could not find the requested resource` error, which
  started 2026-11-26 19:44 (Kyverno 1.20 / Velero 1.18 upgrades) and comes from a
  metadata informer for an API that is no longer served; every currently served
  resource lists fine. The next k3s restart (nightly upgrade) clears it.
- **Uptime Kuma** (3 GB/day, SQLite on local-path): 32 monitors at 60 s. Less
  frequent checks would trade detection latency; left as is (moved to the HDD in the
  third pass instead).
- **Prometheus on NFS**: beyond the dropped series, retention and scrape intervals
  stay (its TSDB moved to the archive HDD in the third pass).

**Biggest remaining lever, not changed here:** ct-srv-claude-agent (CT 100)
writes about 505 MB every 30 minutes (about 20 GB/day, 11% of the total). Its
long-running `claude --continue` session is on an older version than the
installed one, so the auto-updater reinstalls the same npm package (400 MB
binary) every 30 minutes (`.last-update-result.json`: 2.1.303 to 2.1.332,
"success", every run). The fix is `DISABLE_AUTOUPDATER=1` in that CT's Claude
settings plus a scheduled update and session restart; the CT is not managed by
this repo, so it is left to the owner. (Third pass: the owner retired the agents
and the CT is stopped.)

### Write-rate reduction, third pass (2026-11-29, 88% used)

Four cuts the owner approved, same method as the second pass
(`scripts/nvme-write-sample.sh`, `/proc/<pid>/io`, cgroup `io.stat`, Prometheus
`rate(node_disk_written_bytes_total[...])`). Host NVMe before: 169 GB/day (24 h),
178 GB/day (7 d).

| Change                                                                                                                                                            | PR                         | Before                                                                                         | After                                                                         |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------- | ---------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------- |
| ct-srv-claude-agent (CT 100) stopped, `onboot: 0` (not in Terraform; still in the nightly vzdump, a stopped CT backs up in stop mode, tested)                     | docs only                  | `vm-100-disk-0` 19.5 GB/day (7 d), 20 GB/day in the 12 h before the stop                       | 0                                                                             |
| Enshrouded live savegame on tmpfs, flushed to disk every 30 min and on stop (the server saves about once a minute with nobody online and has no interval setting) | #1381                      | `enshrouded_server.exe` 3.3 GB/day; `vm-302-disk-0` 5.6 GB/day (24 h)                          | about 0.1 GB/day of flushes; `vm-302-disk-0` 2.3 to 2.4 GB/day (30 to 45 min) |
| Prometheus TSDB and Loki state to the archive HDD (`nfs-hdd`, ADR-089)                                                                                            | #1383, #1384, #1385        | Prometheus 5.2 GB/day, Loki about 1 GB/day (`write_bytes`); `vm-220-disk-1` 11.7 GB/day (24 h) | `vm-220-disk-1` 2.6 to 2.7 GB/day (30 to 45 min)                              |
| Uptime Kuma SQLite to an archive-HDD zvol (ADR-089)                                                                                                               | #1386, #1388, #1389, #1390 | 3.0 GB/day (cgroup `io.stat`, 47 h) on `vm-213-disk-0`                                         | 0 on the NVMe (`io.stat` sda wbytes 0, sdb 2.5 GB/day)                        |
| k3s node journals shipped to Loki by Alloy, then journald `Storage=volatile`, `RuntimeMaxUse=128M`                                                                | #1380, #1382               | journald `write_bytes` 2.1 GB/day (k3s-11 1.13, k3s-12 0.53, k3s-13 0.41)                      | no writes to `/var/log/journal`                                               |

Journal shipping was checked before anything went volatile: `{job="node/journal"}`
carries `host`, `unit` (kernel lines `unit="kernel"`), `level` and
`syslog_identifier`, and per-minute line counts in Loki matched `journalctl` on each
node, including across the Loki restart of the storage move.

Host NVMe after (all changes live, quiet evening hours): 80 GB/day over 30 minutes,
77 GB/day over 45 minutes (`vm-213-disk-0` 4.7 to 7.7, `vm-212-disk-0` 6.6,
`vm-211-disk-0` 25.5, Garage metadata `vm-211-disk-1` 14.6 to 19.8, media-acq 7.1).
The same 30-minute sample before the changes read 274 GB/day, but 137 of that was one
Garage metadata burst, so the short windows are not a fair pair. Summing the measured
sources gives about 37 GB/day removed: from 169 to roughly 130 GB/day as a 24-hour
average.

**Projection.** 12 points left at 0.52 TB per point is about 6.2 TB: about 48 days at
130 GB/day, about 37 days at the old 169, and about 78 days if the 80 GB/day evening
rate held all day (it will not, daytime has Hydra searches and backups). Re-check
`rate(node_disk_written_bytes_total{device="nvme0n1"}[7d])` on 2026-12-06.

**Not done, with reason:**

- **Journals of the Proxmox host and the LXCs.** journald `write_bytes` per day: host
  0.11, CT 302 0.33 (mostly Enshrouded's stdout, which duplicates its own log file),
  CT 201 0.21, the other LXCs 0.01 to 0.1 each, about 1 GB/day in total. Only CT 200,
  205, 301 and 302 run a log shipper (Alloy, `monitoring_agent`, shared with the
  Raspberry Pis); the host and five LXCs have none. Not cheap for about 1 GB/day.
- **Enshrouded update check every 15 minutes.** One run writes about 86 KB (SteamCMD
  logs and app info), about 8 MB/day. Left alone.
- **Old Prometheus and Loki volumes.** PVs `pvc-60079a83…` and `pvc-86d3eae7…`
  (`nfs-client`, `Retain`) are `Released` and still hold the pre-move data on
  `vm-220-disk-1` as the rollback copy. They cost no writes; delete them
  (`kubectl delete pv` plus the directories under `/nfs-data/k8s-general/monitoring/`)
  once the HDD copies have run a week.
- **Biggest remaining sources:** k3s server root (kine) about 25 to 45 GB/day,
  Garage metadata 13 GB/day average with bursts above 100, media-acq 7 to 30 GB/day
  (NZBHydra2 searches).

### Write-rate reduction, fourth pass (2026-12-30, 97% used)

SMART also reports `Critical Warning: 0x04` (reliability degraded) now; spare is 100%
and media errors are 0. Host writes before: 132 GB/day (7 d), 109 GB/day (24 h).

| Change                                                                                     | Before (24 h)                                  |
| ------------------------------------------------------------------------------------------ | ---------------------------------------------- |
| NZBHydra2 H2 database on the archive HDD (`/media/.appdata/nzbhydra2-database`)            | `vm-202-disk-0` 21.2 GB/day, nearly all of it  |
| Garage metadata disk (`vm-srv-k3s-11` scsi1) on the archive HDD (`archive-vm`)             | `vm-211-disk-1` 8.7 GB/day                     |
| 8 GiB zstd zram swap ahead of the swap LV (`pve_power_zram_size_mib`)                      | `pve-swap` 4.0 GB/day                          |

Garage's objects were already on that HDD, so its metadata now shares their failure
domain instead of depending on two disks. The 6-hourly metadata snapshots are on the
same HDD; the restore path is unchanged. NZBHydra2 keeps its config and weekly backup
zip on the container disk; the database holds only search history and statistics.

What remains is mostly kine (`vm-211-disk-0`, 28 GB/day). It stays on the NVMe: it is
the datastore of the whole cluster (ADR-019).

**Undo after the NVMe is replaced** (reverting the PR alone does not move data back):

1. Garage: `qm disk move 211 scsi1 local-lvm` on `pve-mgmt-01` (online), then remove the
   `vmid: 211` entry from `pve_host_mounts_vm_disks`.
2. NZBHydra2: stop the container, copy `/media/.appdata/nzbhydra2-database/` to
   `/opt/media-acq/nzbhydra2/config/database/`, remove the bind mount from the compose
   file and the directory task from `media_acquisition`, start it again.
3. zram: set `pve_power_zram_size_mib: 0` and run `pve_power`; the role removes it.
   Keeping it is also fine on a healthy drive.

The third pass moved Prometheus, Loki and Uptime Kuma; ADR-089 describes that move.

**Honesty note on the earlier Section G right-sizing pass**: that work
(`feat/section-g-right-sizing`) bumped four Kubernetes pod memory *requests* --
a scheduling hint inside the k3s guests, not a change to actual memory consumption,
and entirely unrelated to the Proxmox host's own swap (a different memory domain).
It does not reduce host swap and was never going to; the swappiness change above is
the real lever for that specific problem. Correcting this here since the operator's
original request assumed a connection between the two that doesn't actually hold.

## Power and thermal efficiency

Reviewed for real headroom (lower power/heat without hurting performance), using
the RAPL power metrics built for Section G's power dashboard to actually measure
rather than guess.

**Current state (2026-08-22), measured live:**

- Governor: `schedutil` on all cores (dynamic, appropriate for a host mixing
  latency-sensitive services — Authelia, Traefik, ArgoCD — with idle periods;
  neither `performance` (wastes power sitting at max clocks) nor `powersave`
  (would hurt those latency-sensitive paths) would be a better default).
- CPU temp (Tctl): 62°C. NVMe temp: 54.85°C. Both comfortably below their
  respective throttle thresholds (this repo's own `ProxmoxHostHighTemp` alert
  fires at 85°C) — no thermal problem exists to fix, confirmed via `dmesg`
  showing zero throttle events.
- CPU package power draw (RAPL, measured directly): **10.15W average** over a
  10-second window at the host's current everyday load. For reference, this
  Ryzen 5825U's typical mobile/embedded TDP range is roughly 15-28W depending on
  cTDP configuration — 10W at ordinary load is already a reasonably efficient
  operating point, not an obviously wasteful one.

**Real finding: `amd_pstate=active` has never actually taken effect.**
`ansible/roles/pve_power` has deployed a GRUB drop-in
(`/etc/default/grub.d/amd_pstate.cfg`, created 2026-08-17) intending to switch
from software-driven `passive` mode to hardware-managed `active` mode (which
also enables EPP — Energy Performance Preference — a more responsive,
generally more power-efficient scheduling hint than passive mode's `schedutil`
alone). Checked live: the running kernel's `amd_pstate/status` is still
`passive`, and `/proc/cmdline` confirms it. Traced why: the host's last boot
was 2026-08-15, two days *before* the drop-in was even created — `update-grub`
has run since then (confirmed: `/boot/grub/grub.cfg` already contains
`amd_pstate=active` from the drop-in, correctly layered after the base
`amd_pstate=passive` default), but the host itself hasn't rebooted to actually
load that config. The fix has been fully ready and waiting for 5 days.

One silent consequence of this: `pve-cpu-power.service` (the unit that sets
EPP to `balance_power` on every boot) has been reporting `SUCCESS` this whole
time, but that's misleading — its `ExecStartPost` line swallows failures
(`|| true`) by design, and the EPP sysfs path
(`.../cpufreq/energy_performance_preference`) doesn't exist at all under
`passive` mode. The EPP setting has never once actually applied since this
role was written; it's been silently writing to a path that isn't there.

**Not applied — flagged for the operator, not decided unilaterally.** Loading
the pending `active` mode requires a host reboot, which takes down all 3 k3s
VMs and everything they run, however briefly. That's a real, if likely small
(minutes), user-facing outage, and per the operator's own standing instruction
this isn't a call to make without a green light. Expected payoff: AMD's own
guidance and general community benchmarking suggest `active` mode with EPP
typically yields modest additional efficiency over `passive` mode +
`schedutil` — real, but not transformative; this host is not currently in an
obviously wasteful state to begin with (see the 10.15W baseline above). The
10.15W figure is recorded specifically so a real before/after comparison is
possible whenever the reboot happens, rather than a vague "should be better."

**Investigated, not enough data yet**: whether PBS/vzdump's 03:00 nightly
schedule overlaps meaningfully with any lower-draw window worth aligning to.
No historical RAPL data exists yet to check this against (metrics collection
was only just built — see Section E/G — and is still blocked from reaching
Prometheus by the same unapplied `fwd_04a_srv_monitoring` Terraform firewall
rule as the rest of this host's metrics). 03:00 is already a reasonable choice
on general principle (low interactive-use hours for a single-operator
homelab) and there's no concrete evidence it's wrong — not changed without
real data to justify a change either way. Revisit once RAPL history actually
accumulates in Prometheus.

### Update, 2026-08-23: reboot done, a real governor/EPP bug found and fixed

The operator executed the reboot (`docs/RUNBOOK-maintenance-window-restart-
batch.md`). Confirmed live: `amd_pstate=active` genuinely in effect
(`scaling_driver` reads `amd-pstate-epp`, not the old `amd-pstate`), and the
`energy_performance_preference` sysfs path now exists and is readable, as
predicted above.

**A real bug the reboot exposed**: `scaling_available_governors` under active
mode is just `performance powersave` -- `schedutil` (this role's configured
governor) isn't offered under active mode at all. `pve-cpu-power.service`'s
`ExecStart` (`cpupower frequency-set -g schedutil`) failed (exit 237) every
time it ran post-reboot, which meant its `ExecStartPost` (the EPP-setting
line) never ran either -- EPP stayed at the driver's own default
(`balance_performance`), not the intended `balance_power`. Fixed by changing
`pve_power_cpu_governor` to `powersave` (the correct active-mode choice --
EPP does the actual fine-grained tuning from there) and re-running the role
live, no further reboot needed. Verified: `systemctl status
pve-cpu-power.service` now shows both `ExecStart` and `ExecStartPost`
succeeding, `scaling_governor` reads `powersave`, `energy_performance_
preference` reads `balance_power`.

**Power measurement, with an honest caveat**: three 10-second RAPL samples
right after the fix read 16.10W / 18.98W / 17.77W, then 15.46W on a fourth
sample a bit later -- all higher than the 10.15W baseline, which looks like a
regression at first glance but isn't a clean comparison: host load was
genuinely elevated during every one of these samples (1-min load average
11.65-15.20, all 3 k3s VMs' qemu processes visibly busy in `ps aux`, this
session's own concurrent Ansible/kubectl activity a real contributor) against
whatever quieter moment the original 10.15W figure was captured at ("the
host's current everyday load" -- not a controlled idle baseline either, in
fairness). The correctness of the fix itself isn't in question -- EPP and
governor are now verifiably set to the intended values, where before they
silently weren't (a strictly better starting point than before, regardless of
what the wattage happens to read under load) -- but a real, comparable
before/after number needs both sides measured at genuinely matched load, which
this pass didn't have. Recorded here rather than cherry-picking a flattering
number or omitting the result. **Follow-up**: re-sample RAPL during a genuinely
idle window (once `node-exporter-pve` actually reaches Prometheus -- still
blocked, see above -- this becomes a Grafana query instead of a manual SSH
sample, and idle-window comparisons get much easier).

**Update, same night, load-controlled re-measurement**: waited for load to
settle (1-min average ~2.0-2.2, close to whatever "everyday load" the
original 10.15W baseline was likely taken at, though that figure was never a
controlled idle measurement either) rather than publish the earlier
load-confounded numbers as the final word. Three fresh 10-second samples at
load 2.06-2.16: **15.12W / 15.16W / 16.23W** -- consistently higher than the
10.15W baseline, and this time NOT explainable by load alone.

Checked why: `scaling_cur_freq` reads ~3.5GHz at this same "idle-ish" load
(`scaling_min_freq` is 1.1GHz, `scaling_max_freq` 4.5GHz) -- under
`powersave` governor + `balance_power` EPP, both correctly set (verified
directly in sysfs, not assumed), the clock isn't dropping anywhere near its
floor at this load level. **Honest conclusion**: for this specific chip and
this host's actual bursty mixed workload (many small containerd/qemu
processes causing frequent brief activity rather than sustained idle), AMD
P-State active mode with `balance_power` EPP does not show a measurable
power improvement over the previous passive-mode + `schedutil` baseline --
if anything the real, load-matched numbers trend higher. This contradicts
the "modest additional efficiency" expectation stated when this fix was
first identified as pending; that expectation was based on general AMD/
community guidance, not a measurement on this exact hardware, and the
measurement is what should win. The EPP/governor fix itself was still worth
doing (a config that silently never applied is a config bug regardless of
the wattage outcome), but it should not be presented as a proven power win.

**Actually tried the more aggressive EPP preset before concluding anything**:
`energy_performance_preference=power` (one step past `balance_power`, no
reboot needed -- a live, reversible sysfs write like the EPP change already
was) gave 14.55W / 15.88W / 17.22W across three more samples at load
1.77-1.85 -- slightly *lower* load than the `balance_power` samples above,
essentially the same wattage range. `scaling_cur_freq` was still ~4.1GHz at
this lower load under the maximally power-biased EPP setting, confirming
this isn't an EPP-tuning problem: the clock simply isn't dropping much for
this host's actual bursty multi-process workload regardless of which EPP
preset is asked for. Reverted live back to `balance_power` afterward to
match the committed config -- the experiment didn't find a better setting
worth keeping, so nothing was left diverged from git.

**Not reverted to passive mode** -- that's a real reboot, a bigger action
than the EPP experiment above, and stays a data point for the operator's own
call rather than a unilateral one (matches the "no risky changes without
flagging" standing instruction this whole workstream operated under). If
lower draw genuinely matters more than the EPP-based tuning this pass tried,
reverting `amd_pstate` to `passive` (the measured-better baseline) is the
next real option -- not attempted here.

## Topology reality — this is not an HA cluster

`pve-mgmt-01` is a single point of failure for compute. There is no way to make this
genuinely zero-downtime with this hardware, and no configuration should pretend
otherwise. The actual design target is **fast, tested recovery**, not high availability
— every stateful component has a documented restore procedure (see per-service READMEs
under `kubernetes/apps/*/README.md` and `kubernetes/system/*/README.md`), backups are
proven restorable (not just scheduled), and the RTO/RPO this implies is measured in
minutes-to-hours for a full rebuild, not seconds of failover.

The two RPis are the one piece of real redundancy in this homelab: DNS (AdGuard +
Unbound) is VRRP-paired between them via keepalived, so losing either one individually
doesn't take down name resolution for the network. This was demonstrated live during the
2026-08-13 recovery (LEDGER Entry 45) — stopping the standby's DNS service had zero
impact on the network's actual resolution path, because the VIP stayed on the primary
throughout.

The opposite direction was rehearsed on 2026-11-27: `docker stop adguardhome` on
`rpi-srv-01` (the VIP holder). `chk_dns` (interval 3 s, fall 2) failed after 5 s and the
VIP was on `rpi-srv-02` 8.1 s after the stop. Queries for fresh names through the VIP from
a k3s node failed for 8.7 s (connection refused, then timeouts), the same through
the cluster's CoreDNS, then answered again. After `docker start adguardhome` the VIP
returned to `rpi-srv-01` (rise 2, priority 150) about 10 s later with no failed query.
Tightening `chk_dns` would shorten the gap but makes a single slow answer move the VIP;
left as is.

RPi SD cards are write-fragile — the same general class of concern as the boot NVMe, at
smaller scale. `rpi-srv-01` runs DNS/edge only from its SD card, never databases or heavy
logging. `rpi-srv-02` has a 120 GB SATA SSD behind a JMicron JMS583 USB bridge
(`152d:0583`, kept off UAS with a `usb-storage` quirk because it dropped off the bus under
UAS on 2026-11-19). Since 2026-11-27 it boots from that SSD (`sda2` boot, `sda3` root,
`sda1` data at `/mnt/ssd`), with the SD card left as the bootloader's fallback:
`docs/runbooks/rpi-srv-02-ssd-boot.md`.

## What NOT to do to this hardware

- Don't reintroduce etcd, ZFS on the boot pool, or Longhorn without a specific, measured
  reason that outweighs the write-amplification history above — "it's the more standard
  choice" is not sufficient justification given this drive's specific failure mode.
- Don't schedule heavy, bursty write workloads (large image pulls, ML model downloads,
  bulk backups) without considering contention — this recovery's own bulk 30-app
  ApplicationSet deploy caused several Postgres instances' `initdb` to get interrupted
  purely from simultaneous I/O contention, not a bug in any individual app.
- Don't put databases or write-heavy state on the Immich USB stick or the RPi SD cards —
  both are fine for their current, deliberately write-once/read-many or read-mostly
  roles, not for anything else.
