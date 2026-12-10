# ADR-036: Pod Topology Spread to Prevent Single-Node Workload Concentration

**Date:** 2026-08-29
**Status:** Accepted; the soft `nodeAffinity` prevention is applied (see the
2026-12-10 amendment at the end).

**2026-08-29 correction (found during implementation, before any edit was
made to Garage's manifest):** this ADR originally listed Garage among the
NFS-backed pods safe to reschedule, based on `garage-data-archive`'s PV
being NFS-backed. That's true for `garage-data-archive`, but Garage also
has a second, separate volume — `garage-meta` — which is a **hostPath on
`vm-srv-k3s-11`'s own dedicated disk** (`/mnt/garage-meta-dedicated`),
pinned via an explicit `nodeSelector: kubernetes.io/hostname:
vm-srv-k3s-11` in `kubernetes/apps/garage/garage.yml`. This is deliberate,
documented, correct: ADR-024 moved Garage's LMDB metadata off `local-path`
onto a dedicated disk specifically because LMDB is corruption-sensitive to
the kind of I/O contention `local-path`/NFS didn't reliably isolate.
**Garage is removed from the reschedule list below and must not get a
`NotIn -11` node-affinity change** — the two other NFS-backed pods it was
originally grouped with (`immich-postgres`, `postgres-paperless`) have no
such hidden pin (checked directly, no nodeSelector/hostPath on either) and
remain safe.

**2026-08-29 correction (mechanism):** implementation found
`topologySpreadConstraints` doesn't achieve the intended effect here —
it spreads *replicas of the same workload* apart from each other, but
every pod in the reschedule list below is a single-replica, unrelated
workload; there's nothing for a spread constraint to balance against.
Switched to soft `nodeAffinity`
(`preferredDuringSchedulingIgnoredDuringExecution`, weight 100,
`kubernetes.io/hostname NotIn [vm-srv-k3s-11]`) instead — same "soft
preference, not a hard rule" intent as originally decided, different
mechanism. The "Prevention" section below is updated accordingly.

## Context

`vm-srv-k3s-11` hung completely (SSH, guest-agent, and the QEMU monitor's
`info block` query all timed out; `info status` still answered, so the QEMU
process itself was alive — the guest OS was wedged, not the hypervisor).
Host-level `iostat` showed the LVM-thin devices backing this VM's disk at
87-100% utilization. The operator force-stopped and restarted the VM
(`qm stop 211 --skiplock 1` / `qm start 211`); the API server and all 3
nodes came back Ready. `headscale`'s own pod was never itself unhealthy
(stayed `2/2 Running` throughout) — it was unreachable because its node was
down, not because the pod crashed.

**Storage was still saturated after the restart**, independently
re-confirmed for this ADR (`iostat -x` on `pve-mgmt-01`, not assumed from
the incident report): the LVM-thin data/metadata devices sat at 97-99.9%
utilization, with discard latency spiking to 734ms on the physical NVMe.

## Root cause — verified, and more specific than the initial hypothesis

The initial working theory was that `local-path` StorageClass PVCs are
node-affine by design, and that this had pinned nearly the entire stateful
workload to `vm-srv-k3s-11` over time. **Checked directly rather than
assumed, and only partly true:**

- `local-path` PVCs (the genuinely node-pinned ones) are **already
  reasonably distributed**: 6 on `vm-srv-k3s-11`, 4 on `vm-srv-k3s-12`, 4 on
  `vm-srv-k3s-13` (`kubectl get pv -o custom-columns=...`, cross-referenced
  against each PV's `nodeAffinity`). The `-11` set is
  `postgres-n8n-1`, `home-assistant-config`, `postgres-authelia-1`,
  `tailscale-router-state`, `data-vault-0`, `open-webui-data` — real, but
  not "essentially everything."
- Garage's and Immich's library volumes (`garage-data-archive`,
  `immich-library-usb`) — assumed node-pinned, since they're statically
  provisioned rather than dynamically via a StorageClass — are **actually
  NFS-backed** (`nfsvers=4.1` in each PV's `mountOptions`). Not node-pinned
  at all. (Garage separately has a second, genuinely node-pinned volume,
  `garage-meta` — see the 2026-08-29 correction above; that one is a real,
  deliberate exception, not part of this finding.)
- Cross-referencing live pod placement against this: the pods actually
  concentrated on `-11` right now — Garage, `immich-postgres`,
  `postgres-paperless`, every ArgoCD component (7 pods), Alertmanager,
  Grafana, `kube-state-metrics`, the Prometheus Operator, all 5 Loki pods,
  the blackbox/SNMP exporters, Tempo, plus the 6 genuinely-pinned
  `local-path` pods above — are overwhelmingly backed by **`nfs-client`
  storage or no storage at all**, not `local-path`.

**The real cause: nothing in this cluster has ever enforced pod spread.**
No `topologySpreadConstraints`, no `podAntiAffinity`, anywhere (`grep`
across every Helm-values `Application` and every plain Deployment/
StatefulSet manifest — zero matches). The workloads above aren't stuck on
`-11` by a storage constraint; they've simply never been moved since
whenever they first landed there — most plausibly because `-11` is the
original control-plane node and existed before `-12`/`-13` were fully
loaded up, and the default scheduler has no reason to actively rebalance
already-running pods away from a node once they're placed. This is
scheduling inertia, not a hard constraint — which is good news: most of it
is safe to fix by simply rescheduling, not by migrating data.

**Demonstrated live, not just inferred**: while investigating this (see
Verification below), a single routine operation — a full-cluster Velero
backup, the same kind that runs on schedule every night — was enough to tip
both `vm-srv-k3s-11` and `vm-srv-k3s-12` briefly `NotReady`. Deleting that
backup brought both back to `Ready` within seconds. This cluster's current
concentration is fragile enough that normal, expected operations can
destabilize it, not just unusual load.

This is very likely the real mechanism behind the `REL-012c`-class disk
I/O contention symptoms this repo already documents from earlier incidents,
and is consistent with the chronic-looking restart counts found while
investigating this (`postgres-n8n-1`: 121 restarts; several `kube-system`/
`kyverno`/`crowdsec` pods in the low hundreds) — a recurring pattern, not a
one-off.

## Decision

1. **Reschedule the NFS-backed / storage-less pods currently concentrated
   on `-11` onto `-12`/`-13`**, one at a time, verified healthy before
   moving to the next. No PV-level data migration is needed for these —
   deleting the pod (or `kubectl rollout restart` for a Deployment) is
   sufficient, since the data lives on NFS and follows the pod to wherever
   it's rescheduled. This is a scheduling change, not a storage migration.
2. **Add a soft node anti-affinity preference away from `-11` to the
   workloads above** (`preferredDuringSchedulingIgnoredDuringExecution`,
   not a hard requirement — see the 2026-08-29 mechanism correction above
   for why `nodeAffinity` rather than `topologySpreadConstraints`), so this
   doesn't silently re-accumulate on `-11` again. Soft rather than hard:
   this is a 3-node cluster with real, uneven resource profiles (one
   control-plane node, two workers) — a hard constraint risks pods going
   `Pending` when a genuinely-justified imbalance exists (e.g. control-plane-
   only tolerations), which is a worse failure mode than an imperfect
   spread.
3. **Leave the genuinely `local-path`-pinned pods alone for now**
   (`postgres-n8n-1`, `postgres-authelia-1`, `data-vault-0`, and the other
   three on `-11`). They're a real but modest contributor (6 of 14 total
   `local-path` PVCs), already not wildly unbalanced, and migrating them
   requires the higher-risk manual-copy procedure (`docs/HARDWARE.md`'s own
   guardrail for PV-level changes: snapshot first, no CSI snapshot
   capability on this cluster, so a real data copy via a throwaway pod).
   Revisit only if `-11` is still hot after step 1-2 land and are proven
   over a real observation window.

## Rebalance procedure (step 1 — no data migration, NFS-backed only)

For each pod in the reschedule list below, **one at a time**, during a
deliberately low-traffic window, not as a single bulk operation:

1. Confirm a recent Velero backup exists and actually completed (see
   Verification below for today's — do not skip this because "it's just a
   reschedule," per `CLAUDE.md` guardrail 1).
2. Delete the pod (or `kubectl rollout restart deployment/<name> -n
   <namespace>` for Deployments; for the ArgoCD `application-controller`
   StatefulSet specifically, a plain pod delete is the equivalent — it has
   no PVC, its state lives in the cluster's own etcd-equivalent).
3. Wait for the replacement to be `Ready`, then verify against **real
   content**, not just pod status — examples: `immich-postgres` — a real
   query returns the expected row counts; `argocd-application-controller`
   — Applications resume syncing (watch for the `Unknown` wave to clear,
   the way it did after today's incident restart); Loki — a live log query
   against a known-recent log line still returns it; Grafana — dashboards
   still load and a panel backed by a persisted datasource still renders.
4. Only proceed to the next pod once the current one is confirmed healthy
   against real data, not merely `Running`.

**Reschedule list** (NFS-backed or storage-less, currently on `-11`;
Garage excluded — see the 2026-08-29 correction above, it stays pinned):
`immich-postgres`, `postgres-paperless`, all 7 ArgoCD components
(`application-controller`, `applicationset-controller`, `dex-server`,
`notifications-controller`, `redis`, `repo-server`, `server`),
Alertmanager, Grafana, `kube-state-metrics`, the `kube-prometheus-stack`
operator, all 5 Loki pods (`loki-0`, `loki-chunks-cache-0`,
`loki-gateway`, `loki-results-cache-0`, `loki-wal-fix`), the blackbox and
SNMP exporters, Tempo, `velero` itself.

Given how many of these are core cluster infrastructure (ArgoCD, the
monitoring stack, Velero itself), this should be done as its own
deliberate, watched session — not folded into an unrelated change, and not
run unattended given today's demonstration that a routine operation was
enough to cause a brief `NotReady`.

## Prevention (step 2 — soft node anti-affinity)

**Mechanism updated during implementation — see the 2026-08-29 "mechanism"
correction above.** `topologySpreadConstraints` spreads replicas of the
*same* workload apart; every pod here is a single-replica, unrelated
workload, so there's nothing for a spread constraint to act on. Using soft
`nodeAffinity` instead (`preferredDuringSchedulingIgnoredDuringExecution`,
weight 100, `matchExpressions: kubernetes.io/hostname NotIn
[vm-srv-k3s-11]`) — same "soft preference, not a hard rule" intent, applied
to:

- `kubernetes/system/monitoring/application.yml`'s Helm `values:` —
  `grafana.affinity`, `alertmanager.alertmanagerSpec.affinity`,
  `prometheus.prometheusSpec.affinity`.
- `kubernetes/system/monitoring/loki.yml`'s Helm `values:` —
  `singleBinary.affinity` (chart runs `deploymentMode: SingleBinary`).
- `kubernetes/system/tempo/application.yml`'s Helm `values:` — top-level
  `affinity`.
- `immich-postgres` (`kubernetes/apps/immich/immich.yml`) and
  `postgres-paperless` (`kubernetes/apps/paperless/stack.yml`) — added
  directly to each StatefulSet's `spec.template.spec`. **Garage is
  excluded** — see the 2026-08-29 correction above.
- Added later (see the 2026-12-10 amendment): `kube-state-metrics`, the `kube-prometheus-stack`
  operator pod, Velero's own Deployment, the blackbox/SNMP exporters.
- **ArgoCD's own components are out of scope for a git-only fix**:
  discovered during implementation that `kubernetes/system/argocd/` only
  tracks ConfigMaps/RBAC/notifications/ingressroute/network-policies in
  this repo — the core install itself (server, repo-server, redis, dex,
  notifications-controller, applicationset-controller,
  application-controller) is not sourced from this repo at all, so there's
  no GitOps-tracked manifest to add `affinity` to. (ArgoCD's own install
  does already ship upstream `podAntiAffinity` on some components, but it's
  self-anti-affinity between replicas of the same component, which doesn't
  help — most of these are single-replica.) Fixing this needs either
  vendoring ArgoCD's install manifest into this repo or an untracked
  imperative `kubectl patch`, which conflicts with this repo's own IaC
  philosophy — flagged here as a real, separate gap, not fixed as part of
  this ADR.

Exact manifest diffs are implementation work; the manifest-level PR carries
the line-by-line YAML.

## Verification done for this ADR (today, read-only + one reversible check)

- **Disk saturation**: confirmed live via `iostat -x` on `pve-mgmt-01`
  after the VM restart — still 97-99.9% util on the LVM-thin devices, not
  settled just because the VM came back up.
- **`local-path` PVC distribution**: confirmed via `kubectl get pv`
  cross-referenced with each PV's `nodeAffinity` — 6/4/4, not
  "everything on `-11`."
- **Garage/Immich PV backing**: confirmed via each PV's `mountOptions`
  (`nfsvers=4.1`) — NFS, not node-pinned static volumes.
- **ArgoCD's mass `Unknown` sync status**: confirmed as a transient
  reporting artifact of `argocd-application-controller-0` itself having
  just restarted (`startedAt` matched the node-recovery window almost
  exactly) and actively reconciling (live log tail showed real,
  in-progress `Reconciliation completed` events across many apps) — not
  43 independent real failures. Matches this repo's own documented
  precedent for this exact pattern (`docs/RUNBOOK-alert-response.md`).
- **Today's failed Velero backups — confirmed, not assumed**:
  - `daily-backup-20260829050139` (onsite, 05:02): failed with `dial tcp
    ...:3900: connect: connection refused` against Garage — Garage's own
    pod restart timestamp (09:21:58) postdates this failure, confirming
    Garage was genuinely down at that moment (mid-incident), not a
    separate bug. Safe to expect the next scheduled run (or a deliberate
    manual retry, see caveat below) to succeed now that Garage is healthy.
  - `daily-offsite-20260829040039` (R2, 04:00): failed with a completely
    different, unrelated error — `501 NotImplemented: Header
    'x-amz-tagging' with value '' not implemented`. **This is a real,
    separate, chronic bug**, not caused by today's incident — the same
    `daily-offsite` schedule has failed 6 days running
    (2026-08-24 through 2026-08-29, checked directly via `kubectl get
    backups.velero.io`), predating this incident entirely. Cloudflare R2
    doesn't support the S3 object-tagging API call Velero/kopia sends by
    default. **Retrying will not fix this** — it needs its own
    investigation (likely a Velero/kopia config flag to disable tagging
    for the `r2-offsite` `BackupStorageLocation`, or an R2-side setting).
    Flagged here, not fixed — out of scope for this ADR.
- **A real manual verification backup was attempted and deliberately
  aborted**: triggered a one-off full-cluster backup
  (`post-incident-verify-20260829`, 24h TTL) to confirm the onsite path
  end-to-end. Partway through, `vm-srv-k3s-11` and `vm-srv-k3s-12` both
  went briefly `NotReady` — almost certainly this backup's own I/O load
  landing on the same already-concentrated, already-strained node.
  Deleted the backup immediately; both nodes returned to `Ready` within
  seconds, and no other pod showed lasting damage from the blip
  (`kubectl get pods -A` afterward showed only pre-existing, unrelated
  issues — `scrutiny`/`scanopy` `CreateContainerConfigError`, a
  `paperless` crash loop already 11h old — nothing new). **Not
  conclusive proof of causation, but strong enough correlation that a
  full manual backup retry is deliberately not being attempted again
  outside a watched window** — recommend either letting tomorrow's
  scheduled 05:00 run go naturally, or a deliberate, monitored manual
  retry, not an unattended one.

## Trade-offs (accepted)

- Soft spread constraints don't guarantee even distribution — they're a
  scheduling preference, not a hard rule. Accepted because a hard
  constraint risks pods going `Pending` on a 3-node cluster with uneven
  node roles, a worse failure mode than an imperfect spread.
- Rescheduling ArgoCD's own control plane, Velero, and the monitoring
  stack carries real, if brief, availability risk during the move itself
  — accepted because leaving them concentrated is the demonstrated worse
  risk (today's incident, plus the NotReady blip this same investigation
  triggered).
- The `local-path`-pinned pods stay on their current nodes for now,
  including two (`postgres-authelia-1`, `data-vault-0`) that are
  arguably higher-value to rebalance than some of the NFS-backed ones.
  Accepted because they're a smaller share of the real imbalance and the
  migration procedure for them is genuinely higher-risk — sequencing the
  safer fix first, revisiting this only if it proves insufficient.

**2026-09-03 follow-up (k3s-13 is also too small for Prometheus):**
the soft anti-affinity above only excludes `vm-srv-k3s-11`, treating
`-12` (7.5GB) and `-13` (4GB) as interchangeable landing spots. They
aren't: `-13` is the smallest node in the cluster, and Prometheus alone
(no resource requests/limits had ever been set) was observed using
~1.4Gi there -- over a third of the node's entire allocatable memory.
Combined with everything else already soft-preferred onto `-12`/`-13`
by this same ADR, `-13` was found at 100% memory utilization, causing
containerd kill-timeouts and cascading restarts of unrelated pods
scheduled on it (chaos-mesh, kyverno-admission-controller,
nfs-provisioner, freshrss).

Fix: `prometheus.prometheusSpec.affinity` now also excludes `-13`
(forcing it onto `-12` specifically, still a soft preference, not a
hard requirement), plus explicit `resources.requests/limits` (1Gi/2Gi)
so the scheduler accounts for its real footprint instead of treating
it as free. Grafana/Alertmanager/kube-state-metrics are much lighter
(under 400Mi each observed) and are left spread across `-12`/`-13` as
this ADR originally intended -- only Prometheus itself needed the
narrower placement.

A parallel, unrelated contributor to the same `-13` memory pressure
was also found and fixed separately: `onlyoffice` (a different app,
not part of this ADR's reschedule list) had its own explicit
nodeAffinity pinning it to `-13` specifically because it's memory-
heavy -- the opposite of what it should have done on the smallest
node. Moved to `-11` (see `kubernetes/apps/onlyoffice/onlyoffice.yml`).

## Consequences

- Prevention landed as soft `nodeAffinity`, not `topologySpreadConstraints`
  (see the mechanism correction at the top); no `topologySpreadConstraints`
  exist in this repo. No dedicated runbook for the pod-by-pod reschedule was
  written; the procedure above is the only record of it.
- `daily-offsite`'s R2 tagging bug was fixed separately in ADR-038.
- No live changes were made by this ADR itself — the one live action
  taken during its investigation (the verification backup) was
  deliberately reverted, not left in place.

## Amendment (2026-12-10): what actually shipped

The Consequences section still listed `topologySpreadConstraints` manifest PRs as
pending, and Prevention listed `kube-state-metrics`, the operator, Velero and the
blackbox/SNMP exporters as still to do. The repo has no `topologySpreadConstraints`
anywhere. The soft `NotIn [vm-srv-k3s-11]` preference is on every workload named in
Prevention, including the formerly pending ones
(`kubernetes/system/monitoring/application.yml` for the operator, kube-state-metrics,
Grafana, Alertmanager and Prometheus, `loki.yml`, `tempo/application.yml`,
`velero/application.yml`, `blackbox-exporter.yml`, `snmp-exporter.yml`,
`immich/immich.yml`, `paperless/stack.yml`). ArgoCD's own components are still
outside it, as Prevention explains. Consequences is updated to match.

## Amendment 2026-12-10: why loki-0 and prometheus-0 sit on vm-srv-k3s-11

Both `loki-0` and `prometheus-0` were found running on `vm-srv-k3s-11` despite the
soft preference above. The preference itself is specified correctly: the live pods
carry `preferredDuringSchedulingIgnoredDuringExecution`, weight 100,
`kubernetes.io/hostname NotIn [vm-srv-k3s-11]` (Prometheus: `[vm-srv-k3s-11,
vm-srv-k3s-13]`), exactly as in the Helm values. Both pods use static NFS PVs
(`nfs-hdd`), so nothing pins them to a node.

They got there through the nightly k3s upgrade (ADR-082). It drains the agents one at
a time with `scripts/k3s/drain-movable.py`; the server is never drained. The
`k3s-auto-upgrade` journal on `pve-mgmt-01` shows both moves:

- `prometheus-0` was evicted from `vm-srv-k3s-12` when that node was drained for the
  v1.35 upgrade. The remaining nodes were `-11` and `-13`, and Prometheus disfavours
  both, so the preference gave the scheduler no reason to pick `-13` over `-11`.
- `loki-0` was evicted from `vm-srv-k3s-13` when that node was drained for the v1.36
  upgrade, a minute after `-12` had been uncordoned. `-12` was the preferred node, but
  everything evicted from `-13` was scheduled in the same burst, onto two nodes whose
  allocatable memory (about 20 GiB) barely covers the cluster's total memory requests
  (about 19.5 GiB). The most likely reason is that `-12` failed the resource fit
  check at that moment; the scheduler events had expired, so this is inferred, not
  shown.

In both cases the rule is "IgnoredDuringExecution": once a pod has landed on `-11`,
nothing moves it back after the drained node returns. The preference only works at
scheduling time, and this cluster's only regular rescheduling event is a drain.

Decision: no manifest change, since nothing is mis-specified. A hard
`requiredDuringScheduling` rule would leave these pods `Pending` during every agent
drain, which is worse than running on `-11` for a while. The pods are not moved by
hand either: the next drain would undo it. If the concentration on `-11` becomes a
problem again, the fix belongs in the upgrade itself: after the last uncordon, evict
the pods whose node violates their preferred node affinity (the descheduler's
`RemovePodsViolatingNodeAffinity` with `preferredDuringSchedulingIgnoredDuringExecution`
does the same thing as a standing job).
