# systemd_failed_units

Writes the failed systemd units of a host into node_exporter's textfile
collector every five minutes, so `SystemdUnitFailed`
(`kubernetes/system/monitoring/silent-failure-alerts.yml`) fires when a unit stays failed.

- `node_systemd_unit_failed{unit="..."}` is 1 per failed unit.
- `node_systemd_failed_units` is the count, 0 on a healthy host.

Only failed units are exported, unlike node_exporter's systemd collector, which
would add five series per unit on every host.

Deployed by the last play of `site.yml` to every host except the k3s nodes,
which the in-cluster node-exporter covers. Fix a failing unit at its cause in
the owning role;
`common_absent_packages` purges packages that only fail inside an LXC.
