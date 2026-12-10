# ADR-095: Prometheus stays in the cluster, not on rpi-srv-02

**Date:** 2026-12-10
**Status:** Accepted (nothing to apply)
**Relates to:** ADR-089 (monitoring state on the archive HDD), ADR-092 (Home Assistant on
rpi-srv-02), docs/HARDWARE.md (NVMe wear)

## Context

The ROADMAP asked whether Prometheus should run on rpi-srv-02's SSD, to take about
8 GB/day off the Proxmox host's boot NVMe and to keep alerting alive while the host is
down. Measured on 2026-12-10:

| Item                    | Value                                                                                                                 |
| ----------------------- | --------------------------------------------------------------------------------------------------------------------- |
| Prometheus TSDB         | 11.5 GB of blocks (30 d, `retentionSize` 12 GiB), 0.3 GB WAL                                                          |
| Prometheus load         | 145k head series, about 3,000 samples/s, 0.9 GB RSS (request 1 GiB, limit 2 GiB)                                      |
| Prometheus writes       | about 6 GB/day for Prometheus and Loki together (`nwritten` of `archive/k8s-monitoring` over 5.9 days of host uptime) |
| Where those writes land | the archive HDD since ADR-089 (2026-11-29), not the NVMe                                                              |
| Host NVMe writes        | 98 to 128 GB/day from 12-02 to 12-07, 308 to 333 GB/day on 12-08 and 12-09; wear 91 %                                 |
| rpi-srv-02              | Pi 4B, 4 cores, 7.9 GB RAM (6.1 GB available), load under 0.5                                                         |
| rpi-srv-02 SSD          | 94 GB, 76 GB used (86 %); `immich-library/snapshots` is 75 GB of it; critical alert at 90 %                           |

## Decision

Prometheus stays in the cluster on its `nfs-hdd` volume. Nothing moves to the Pi.

- **NVMe wear:** the premise is out of date. ADR-089 already moved Prometheus (5.2 GB/day)
  and Loki off the NVMe. Moving Prometheus again saves nothing on the NVMe. The NVMe's
  current writers are elsewhere: per `pve_disk_write_bytes` on 12-10, VM 212 (124 GB/day)
  and VM 213 (100 GB/day), up from about 8 GB/day each three days earlier, driven by
  Renovate job pods writing to their node's disk; then CT 202 (media acquisition, about
  65 GB/day) and VM 211 (about 40 GB/day).
- **Capacity:** the TSDB at current retention (11.5 GB) does not fit in the SSD's 13 GB
  free without crossing the 90 % alert. A 7-day retention (about 3 GB) would fit at about
  89 %, with no room left for the critical-state copies or Home Assistant.
- **Alerting during a host outage:** a Prometheus on the Pi could not scrape the
  in-cluster targets (pod IPs, kubelets through the API) without a second pipeline
  (federation or remote-write from an in-cluster agent), and during a host outage every
  one of those targets is down anyway. The outage itself is already reported off-site:
  the Alertmanager `Watchdog` drives the external dead man's switch, which pages when
  the heartbeats stop.

## Options not taken

- **Full Prometheus on the Pi with short retention.** Duplicates the stack, needs a
  second scrape path into the cluster, and uses the SSD space the backups need.
- **Small Prometheus or Alertmanager on the Pi for Pi-local targets only.** Would alert
  on the Pi's own services during a host outage (AdGuard, the standbys, Home Assistant).
  Not worth a second alerting stack while the dead man's switch covers the outage; worth
  revisiting if the Pi takes over more failover duty.

## Consequences

- The ROADMAP item closes without a change. The NVMe question moves to the real writers:
  Renovate's working directory (emptyDir on the node disk) and the media-acquisition
  container's downloads, each its own change.
- Prometheus keeps its dependency on the archive pool (ADR-089).
