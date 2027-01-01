# pve_lxc_io_limits

Disk bandwidth limits (cgroup2 `io.max`) for the containers that can starve the shared
NVMe. Proxmox has no such setting for container disks.

`/usr/local/bin/lxc-io-limits.sh` runs every minute from `lxc-io-limits.timer`, looks up
the device number of each root disk by its LVM name and writes the limit if it is missing.
Limits must not go into `/etc/pve/lxc/<ctid>.conf` as `lxc.cgroup2.io.max`: device numbers
change between host boots, and a container with a stale number does not start. The role
removes such lines.

A failed run shows up as a failed unit (`SystemdUnitFailed`).

## Variables

| Variable                       | Default                     |
| ------------------------------ | --------------------------- |
| `pve_lxc_io_limits_containers` | containers 200, 201 and 202 |
| `pve_lxc_io_limits_vg`         | `pve`                       |
| `pve_lxc_io_limits_interval`   | `1min`                      |

## Deploy and verify

```sh
cd ansible && ansible-playbook site.yml --limit pve_hosts --tags pve_lxc_io_limits
grep . /sys/fs/cgroup/lxc/*/io.max   # on the host
```

To lift a limit, remove the entry and restart the container. No secrets, nothing to back up.
