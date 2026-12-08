# Uptime Kuma

Uptime/status monitoring (32 active HTTP monitors, status.woitzik.dev behind Authelia).

## Storage

SQLite (`kuma.db`) on the static local PV `uptime-kuma-data-hdd`: an ext4 filesystem on
the zvol `archive/vm/vm-213-disk-1` (archive HDD, PVE storage `archive-vm`), attached to
vm-srv-k3s-13 as `scsi1` by
`ansible/roles/pve_host_mounts` and mounted at `/mnt/uptime-kuma-hdd` by
`ansible/roles/k3s_node_tuning` (`host_vars/vm-srv-k3s-13.yml`). It moved off the boot
NVMe because it wrote about 3 GB/day there; NFS is no option for SQLite. See ADR-089.
The pod is pinned to vm-srv-k3s-13 by the PV and runs with `node-pinned-stateful`
(ADR-083).

## How to restore

1. Scale to 0 (in git: `replicas: 0`).
2. On vm-srv-k3s-13, copy the preserved data into `/mnt/uptime-kuma-hdd/` (Velero
   file-system backup of `uptime-kuma-data`, or a tar), keep ownership (`cp -a`).
3. `sqlite3 /mnt/uptime-kuma-hdd/kuma.db 'PRAGMA integrity_check'`, then scale back up.

If the zvol itself is gone: re-run `site.yml --limit pve-mgmt-01` (creates and attaches
it) and `--limit vm-srv-k3s-13` (formats a blank disk and mounts it), then restore as
above. While the disk is not mounted the mount point is immutable, so Kuma crash-loops
instead of creating an empty database on the root disk.

## Known gotchas

- `UPTIME_KUMA_DISABLE_AUTH=1`: the only access control is the Authelia middleware on
  the IngressRoute in `kubernetes/system/apps-ingressroute.yml`.
