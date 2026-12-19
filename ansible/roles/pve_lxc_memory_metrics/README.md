# pve_lxc_memory_metrics

Per-LXC memory cgroup counters from the Proxmox host as Prometheus metrics.
node_exporter only has host-wide PSI and pve-exporter only API usage figures; this
fills the gap for the `LXCMemory*` alerts.

## What it sets up

- `/usr/local/bin/lxc-memory-metrics.sh` reads every `/sys/fs/cgroup/lxc/<ctid>/`
  cgroup (container name from `/etc/pve/lxc/<ctid>.conf`) and writes
  `lxc_memory.prom` to the node_exporter textfile collector:
  - `lxc_cgroup_memory_events_total{ctid,name,event}` (`memory.events`)
  - `lxc_cgroup_memory_pressure_seconds_total{ctid,name,kind}` (`memory.pressure`, PSI)
  - `lxc_cgroup_memory_current_bytes`, `lxc_cgroup_memory_swap_current_bytes`
  - `lxc_cgroup_memory_high_bytes`, `lxc_cgroup_memory_max_bytes` (`+Inf` when unlimited)
  - `lxc_cgroup_memory_metrics_last_run_timestamp_seconds`
- `lxc-memory-metrics.service` (oneshot, `LogLevelMax=notice` to keep the host
  journal small) and `lxc-memory-metrics.timer`, every
  `pve_lxc_memory_metrics_interval` (default `30s`), first run 1 min after boot.

Alerts: `LXCMemoryThrottled`, `LXCMemoryStall` and `LXCMemoryMetricsStale` in
`kubernetes/system/monitoring/hardware-temp-alerts.yml`.

## Variables

| Variable                              | Default                                     |
| ------------------------------------- | ------------------------------------------- |
| `pve_lxc_memory_metrics_textfile_dir` | `/var/lib/node_exporter/textfile_collector` |
| `pve_lxc_memory_metrics_interval`     | `30s`                                       |

## Deploy

Part of the `pve_hosts` play in `site.yml`.

```sh
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags pve_lxc_memory_metrics --check
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags pve_lxc_memory_metrics
```

## Verify

```sh
systemctl list-timers lxc-memory-metrics.timer
cat /var/lib/node_exporter/textfile_collector/lxc_memory.prom
```

## Dependencies

`node_exporter_native` (textfile collector directory and the exporter that serves it).
No secrets.
