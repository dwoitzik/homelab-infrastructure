# ADR-093: The k3s server node stays schedulable, guarded by eviction and alerts

**Date:** 2026-12-10
**Status:** Accepted, applied
**Relates to:** ADR-015 (single k3s server, kine/SQLite), ADR-083 (node-pinned pod
priority), PR #1485 (kubelet eviction on the server node), docs/archive/ROADMAP-2026-08.md
(the 2026-06-18 taint)

## Context

After the 2026-06-18 incident (load 48 to 90 on `vm-srv-k3s-11` from app pods, Longhorn
replicas and the control plane together) the server node got a `NoSchedule` taint and
the apps moved to the agents. By 2026-09-09 all three nodes had zero taints and nothing
recorded why. Since then the server node has been an ordinary scheduling target.

On 2026-12-07 two Renovate runs on k3s-11 (one started by hand, 2.9 GiB) took
MemAvailable down and load5 to 328; the API server went down for about 20 minutes.
PR #1485 answered with a 2 GiB request for Renovate and kubelet eviction on the server node
(`memory.available` hard 1 GiB, soft 1.5 GiB for 1 minute).

State on 2026-12-10:

| Node                   | Allocatable     | Memory requests | CPU requests | Pods |
| ---------------------- | --------------- | --------------- | ------------ | ---- |
| vm-srv-k3s-11 (server) | 6 CPU, 12.7 GiB | 9.8 GiB (77 %)  | 3.2 (52 %)   | 55   |
| vm-srv-k3s-12          | 4 CPU, 7.8 GiB  | 5.6 GiB (71 %)  | 2.2 (54 %)   | 37   |
| vm-srv-k3s-13          | 4 CPU, 7.8 GiB  | 4.2 GiB (53 %)  | 0.9 (22 %)   | 18   |

Of k3s-11's requests, 9.1 GiB belong to pods that are not DaemonSets (Prometheus 1 GiB,
the ArgoCD application controller 0.9 GiB, paperless, Open WebUI, immich-server, Loki,
Velero, Vault, several Postgres instances). The two agents have 5.8 GiB of request
headroom together. Seven `local-path` PVs are pinned to k3s-11: Vault, the Authelia,
n8n and Firefly CNPG instances, Open WebUI, the Garage metadata volume and the tailnet
router state. The `k3s-server` process itself uses about 2.2 GiB RSS, which no reservation
accounts for.

## Decision

Keep vm-srv-k3s-11 schedulable. Protect the control plane with kubelet eviction and
alert on the conditions that precede an API outage, instead of a taint.

1. **Eviction** (`ansible/roles/k3s_node_tuning`, from #1485): hard 1 GiB, soft 1.5 GiB
   for 1 minute, plus k3s's own disk thresholds (`imagefs`/`nodefs` 5 %), which the
   memory-only flag had dropped (#1559). Kubelet evicts the pod furthest above its
   request, which is the bursting batch pod, before the page cache thrashes and kine
   stalls. ADR-083's priority classes keep the pinned pods (Vault, the databases) above
   the movable ones.
2. **Alerts** (`kubernetes/system/monitoring/control-plane-alerts.yml`, group
   `control-plane.node`, all critical so they reach Discord): selected by
   `kube_node_role{role="control-plane"}`, not by host name.
   - `K3sServerNodeMemoryLow`: MemAvailable below 2 GiB for 5 minutes, ahead of the
     1.5 GiB soft eviction.
   - `K3sServerNodeOverloaded`: load5 above three per CPU for 5 minutes (18 on six CPUs;
     normal is under 2, the 12-07 peak was 328).
   - `K3sServerNodePressure`: a pressure condition on the node, or any eviction there in
     the last 30 minutes. An eviction means the guard worked and something on the node
     is oversized; it is worth a look, not a page at night, but the repo has no
     non-paging push channel, so it goes the same way.
3. No `kube-reserved`. Reserving the k3s-server's 2 GiB would be the textbook step, but
   cluster memory requests (19.5 GiB) are already close to what survives the loss of one
   agent (20.4 GiB), so the reservation would trip `KubeMemoryOvercommitWorkerLoss`
   permanently. The 1 GiB hard eviction threshold already comes off allocatable.

## Options not taken

- **Re-taint `NoSchedule` and move the apps off.** The movable requests (9.1 GiB) do not
  fit the agents' headroom (5.8 GiB). It would need the VMs resized through Terraform
  (k3s-11 down, both agents up, three reboots) and the seven pinned PVs migrated or given
  tolerations. With tolerations the heaviest stateful pods stay on k3s-11 anyway, so the
  taint isolates little. The Proxmox host has 24 GiB free, so growing the agents is
  possible later; it is a capacity change, not something a taint achieves.
- **`PreferNoSchedule` taint.** Only a scoring hint: with the agents near full it moves
  little and makes placement harder to predict.
- **A second server node / embedded etcd.** Out of scope for the hardware (ADR-015).

## Consequences

- The control plane shares memory and CPU with about 50 pods. A burst is handled by
  eviction of the offending pod, not prevented. A burst that outruns the 1-minute soft
  grace and the hard threshold can still stall kine, as on 12-07.
- Prometheus runs on k3s-11 too. On 12-07 the scrape of the node stopped for 12 minutes
  at the worst point, so the new alerts catch the slow build-up, not a sudden stall; that
  case stays with `KubeAPIServerDown` and the external dead man's switch.
- Revisit if the agents get more memory (then re-tainting becomes possible) or if
  `K3sServerNodePressure` fires more than occasionally.

## Verification

- `kubectl get --raw /api/v1/nodes/vm-srv-k3s-11/proxy/configz`: `evictionHard` holds
  memory 1 GiB, imagefs and nodefs 5 %; `evictionSoft` memory 1.5 GiB.
- The three rules load in Prometheus and are inactive; their expressions return the
  server node only.
- Replayed against 2026-12-07 22:00 to 23:10 UTC: load5 was above 18 from 22:38 to
  22:52, so `K3sServerNodeOverloaded` would have fired once Prometheus scraped again.
