# nfs_server

NFS server on the NFS LXC: the export directories and `/etc/exports` for the k3s
`nfs-client` storage class and the static NFS PVs
([ADR-005](../../../docs/decisions/ADR-005-nfs-over-longhorn.md)). Also installs
the Debian `prometheus-node-exporter` package on this host.

## Hosts

`nfs_nodes` (ct-srv-nfs-01), after `common` in the same play.

```sh
cd ansible && ansible-playbook site.yml --limit nfs_nodes --tags nfs_server --check --diff  # dry run first
cd ansible && ansible-playbook site.yml --limit nfs_nodes --tags nfs_server
```

## What it sets up

- Packages `nfs-kernel-server`, `nfs-common`, `prometheus-node-exporter`; both
  services enabled and started.
- One directory per entry in `nfs_server_shares` under `nfs_server_data_dir`
  (`nobody:nogroup`, mode `0777`).
- `nfs_server_extra_exports`: absolute paths that are Proxmox mount points of the
  LXC (`pct set 220 -mpN ...`), for example the Garage data on the archive pool,
  the Immich library and the monitoring state
  ([ADR-089](../../../docs/decisions/ADR-089-monitoring-state-on-archive-hdd.md)).
  The role fails if one of them is not a mount point, so nothing lands on the
  container's root disk by mistake. `subdirs` entries are created inside them
  (one per static PV).
- `/etc/exports` from `templates/exports.j2`: every share and extra export to each
  client in `nfs_server_export_clients` with `nfs_server_export_options`. A change
  runs `exportfs -ra`.

## Variables

| Variable                    | Default                                         |
| --------------------------- | ----------------------------------------------- |
| `nfs_server_data_dir`       | `/nfs-data`                                     |
| `nfs_server_export_clients` | Server VLAN, k3s pod CIDR, k3s service CIDR     |
| `nfs_server_export_options` | `rw,sync,no_subtree_check,no_root_squash`       |
| `nfs_server_shares`         | list of `name`/`description`, one per app       |
| `nfs_server_extra_exports`  | list of `path`/`description`/optional `subdirs` |

Adding a share: append it to `nfs_server_shares` (or `nfs_server_extra_exports`
after adding the mount point in Terraform) and run the role.

## Verify

```sh
exportfs -v
showmount -e localhost
systemctl is-active nfs-kernel-server prometheus-node-exporter
```

## Restore

The role only creates directories and exports; it never touches the data in them.
After rebuilding the LXC, re-add the Proxmox mount points for every
`nfs_server_extra_exports` path before running the role (see the monitoring note in
`DISASTER-RECOVERY.md`). Data restores for the apps behind each share follow
`DISASTER-RECOVERY.md`.
