# node_exporter_native

Prometheus node_exporter as a native systemd service, for hosts outside the `nodes`
group (which gets the containerized exporter from `monitoring_agent`) and outside the
k3s cluster.

## Hosts

Used in these `site.yml` plays: `mgmt_nodes`, `ai_nodes`, `media_acq_nodes`,
`jellyfin_nodes`, `atlantis_nodes` and `pve_hosts`. It is deliberately not on
`k3s_nodes`: the kube-prometheus-stack DaemonSet already binds port 9100 there.

```sh
cd ansible && ansible-playbook site.yml --limit <group> --tags node_exporter_native --check
cd ansible && ansible-playbook site.yml --limit <group> --tags node_exporter_native
```

## What it sets up

- `/usr/local/bin/node_exporter`, downloaded from the GitHub release for
  `node_exporter_native_version` (arm64 or amd64). The download only happens when the
  binary is missing: bumping the version does not replace an installed binary.
- System user `node_exporter` (no shell, no home), added to
  `node_exporter_native_extra_groups`, which the role also creates.
- Textfile collector directory `node_exporter_native_textfile_dir` (root, 0755). Other
  roles write `.prom` files into it, for example `pve_power`, `pve_host_backup`,
  `immich_library_backup`, `pve_lxc_memory_metrics` and `pbs`.
- `node_exporter.service`: listens on `:9100`, excludes `/sys`, `/proc`, `/dev`,
  `/host` and `/etc` mount points from the filesystem collector, `Restart=always`.

## Variables

| Variable                            | Default                                     |
| ----------------------------------- | ------------------------------------------- |
| `node_exporter_native_version`      | `1.11.1`                                    |
| `node_exporter_native_textfile_dir` | `/var/lib/node_exporter/textfile_collector` |
| `node_exporter_native_extra_groups` | `[]` (list of `{name, gid}`)                |

`host_vars/pve-mgmt-01.yml` sets the `rapl` group (gid `rapl_group_gid`) so the
exporter can read the RAPL energy counters that `pve_power` makes group-readable
(ADR-034).

## Verify

```sh
systemctl status node_exporter
curl -s localhost:9100/metrics | head
```

## Dependencies

None. No secrets.
