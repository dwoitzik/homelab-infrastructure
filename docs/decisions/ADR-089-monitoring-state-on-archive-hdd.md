# ADR-089: Monitoring state lives on the archive HDD, not the boot NVMe

**Date:** 2026-11-29
**Status:** Accepted, applied 2026-11-29
**Relates to:** ADR-019 (k3s VM disks stay on the NVMe), ADR-024 (no databases on
NFS or USB storage), ADR-083 (node-pinned pod priority), docs/HARDWARE.md (NVMe wear)

## Context

The boot NVMe of `pve-mgmt-01` reached 88% `percentage_used` with about 0.52 TB written
per percentage point. The owner decided to keep the drive and approved moving the
monitoring stack's local state off it. Measured before the move:

| Workload                        | Where                                                 | Write rate                            |
| ------------------------------- | ----------------------------------------------------- | ------------------------------------- |
| Prometheus TSDB                 | `nfs-client` (CT 220 LV `vm-220-disk-1`, NVMe)        | 5.2 GB/day (`write_bytes`, 3.9 days)  |
| Loki WAL, TSDB index, compactor | `nfs-client` (same LV)                                | about 1 GB/day (`write_bytes`, 1.6 h) |
| Uptime Kuma SQLite              | `local-path` on vm-srv-k3s-13 (`vm-213-disk-0`, NVMe) | 3.0 GB/day (cgroup `io.stat`, 47 h)   |

`docs/HARDWARE.md` and ADR-024 say stateful PVs and databases do not go on USB-attached
storage, and ADR-024 rules out SQLite on NFS. Those rules protect data that matters for
latency or integrity. Monitoring data is the least critical state in the cluster:
Prometheus history and Loki's local state can be lost with no effect on any service,
and Uptime Kuma's history is a convenience. For that data the wear on the only fast disk
outweighs the latency and single-disk risk of the archive HDD.

## Decision

1. **Prometheus and Loki: NFS export from the archive pool.** ZFS dataset
   `archive/k8s-monitoring` (quota 60 GiB, lz4, `atime=off`, `logbias=throughput`;
   `sync=disabled` inherited from `archive`) is bind-mounted into `ct-srv-nfs-01` as
   `mp3` (`/archive-k8s-monitoring`) and exported. StorageClass `nfs-hdd` has no
   provisioner; static PVs `prometheus-db-hdd` (20 GiB) and `loki-storage-hdd` (10 GiB)
   are pre-bound with `claimRef` to the StatefulSet claim names, so the
   `volumeClaimTemplates` stay normal and both pods remain movable between nodes.
2. **Uptime Kuma: a zvol on the archive pool, attached to vm-srv-k3s-13.** SQLite in WAL
   mode needs shared memory and POSIX locks that NFS does not give reliably, so Kuma gets
   a block device instead: zvol `archive/k8s-uptime-kuma` (4 GiB) hotplugged as `scsi1`
   (`backup=0`), ext4 mounted by label at `/mnt/uptime-kuma-hdd`, static local PV
   `uptime-kuma-data-hdd`. Kuma was already pinned to vm-srv-k3s-13 by its `local-path`
   volume and already carries `node-pinned-stateful` (ADR-083), so placement and
   priority do not change.

Options not taken:

- **A second nfs-subdir provisioner for `nfs-hdd`.** One more Deployment and lease for
  two volumes that never change; static PVs follow the existing `garage-data-archive`
  pattern.
- **Prometheus and Loki on HDD zvols as local PVs.** Would pin both to one node and add
  them to the preemption set of ADR-083 for no gain; NFS keeps them movable.
- **Uptime Kuma on the NFS export.** Rejected for the SQLite-on-NFS reasons above.
- **Lower Uptime Kuma check frequency instead.** Trades detection latency; moving the
  writes costs nothing in function.

## Consequences

- Writes leave the NVMe: Prometheus and Loki from `vm-220-disk-1`, Kuma from
  `vm-213-disk-0` (numbers in docs/HARDWARE.md). The archive HDD takes them; it already
  takes PBS, Garage data and media, and the load is small next to those.
- Prometheus and Loki now depend on the archive pool and its USB bridge. If `archive`
  goes away, metrics, logs and Kuma stop; the services they watch do not. The pool has
  no redundancy (docs/HARDWARE.md), so this data can be lost with it; Velero's nightly
  file-system backup copies the Kuma and Prometheus volumes into Garage, which lives on
  the same pool, so it is not an independent copy.
- With `sync=disabled` a host power loss can lose the last seconds of writes. ZFS commits
  whole transaction groups, so files are consistent, not torn.
- `ct-srv-nfs-01`'s mount points are not Terraform-managed (`mount_point` is in
  `ignore_changes`, the provider force-replaces the container on any change); `mp3` is
  recorded next to `mp1`/`mp2` in `terraform/stacks/proxmox/lxc.tf`. The zvol attach is
  Ansible (`pve_host_mounts_vm_disks`), because Terraform ignores the k3s VMs' disks.
- If the zvol is missing at boot, `/mnt/uptime-kuma-hdd` is immutable while unmounted,
  so Kuma fails instead of starting with an empty database on the root disk.
- The old Prometheus and Loki PVs (`pvc-60079a83…`, `pvc-86d3eae7…`) are `Released`
  with `Retain`; their data stays on the NVMe LV as the rollback copy until deleted.

## Verification

After the move: Prometheus `prometheus_tsdb_lowest_timestamp_seconds` unchanged
(history kept), 61/61 targets up, 61 rule groups evaluating; Loki answers queries from
7 days back and per-node journal line counts in Loki match `journalctl` across the
downtime window; Kuma `PRAGMA integrity_check` ok, 33 monitors and all heartbeat rows
present, new heartbeats written on `/dev/sdb`.

## Amendment: the zvol goes through a PVE storage

The first version attached the zvol by its raw path (`/dev/zvol/archive/k8s-uptime-kuma`).
Proxmox cannot snapshot a disk given as a raw path ("snapshot feature is not
available"), so `qm snapshot 213` failed and the k3s auto-upgrade (ADR-082) aborted
before upgrading anything on its first real minor upgrade.

The zvol is now `archive/vm/vm-213-disk-1`, a volume of the zfspool storage
`archive-vm` (pool `archive/vm`, added by `ansible/roles/pve_host_mounts`), attached as
`archive-vm:vm-213-disk-1` with the same serial, so the guest's by-label mount and the
local PV are unchanged. `qm snapshot` then takes a ZFS snapshot of it alongside the
LVM-thin snapshot of the boot disk, and a rollback restores both. `backup=0` stays:
vzdump still skips it and Velero covers the data.

The storage is defined by Ansible, not by `terraform/stacks/proxmox` where other custom
storage would go: creating storage needs `Datastore.Allocate`, and the Terraform API
token (no expiry) is kept without it.
