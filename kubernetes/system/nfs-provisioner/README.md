# nfs-subdir-external-provisioner

Backs the `nfs-client` StorageClass — dynamic PV provisioning against the NFS server
LXC (`ct-srv-nfs-01`, `10.0.20.100:/nfs-data/k8s-general`). Used for bulk/shared data
without its own locking-sensitive embedded database. It is not the cluster default
(`defaultClass: false` in `application.yml`; `local-path` is), so every PVC that wants
it sets `storageClassName: nfs-client`. `/nfs-data` is an ext4 volume on `local-lvm`,
not ZFS, and is excluded from PBS (`backup=0`); Velero is its only backup.

## Not safe for embedded databases

NFS's locking/WAL model is incompatible with how SQLite/BoltDB-class engines manage
concurrent access — Garage's metadata store corrupted this way in practice (see
`docs/k3s-architecture.md`). Every app found to be SQLite-backed was migrated to
`local-path` instead. New apps with an embedded DB should default to `local-path`, not
this.

## HDD-backed `nfs-hdd` (static PVs, no provisioner)

`nfs-hdd` (`kubernetes/system/monitoring/storage-nfs-hdd.yml`) is a StorageClass
without a provisioner for state that must stay off the boot NVMe: the CT220 export
`/archive-k8s-monitoring` is the ZFS dataset `archive/k8s-monitoring` on the archive HDD
(bind mount `mp3`). Each volume is a static PV pre-bound with `claimRef` to its claim:
Prometheus (`prometheus-db-hdd`) and Loki (`loki-storage-hdd`). A new volume needs a
directory in `nfs_server_extra_exports[].subdirs` and a PV. See ADR-089.

## Dependencies

The NFS server LXC being up and the export reachable.
