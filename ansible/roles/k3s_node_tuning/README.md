# k3s_node_tuning

Guest-side tuning for the k3s VMs (`k3s_nodes`). Their disks live on the host's
DRAM-less NVMe thin pool (ADR-015, ADR-019), so most of this reduces writes; the rest
is kubelet and DNS configuration that a rebuilt node needs. k3s itself is installed by
`ansible/k3s-cluster/`, not by this role.

## What it sets up

All k3s nodes:

- `nfs-common`, for the `nfs-client` PVCs and the static Garage PV kubelet mounts.
- Root filesystem (by UUID, fstab and live remount): `noatime`, `nodiscard`,
  `commit=60`. Existing atime/commit/discard options are stripped first. Online
  discard stays off; the weekly `fstrim.timer` trims instead.
- `/etc/systemd/journald.conf.d/write-reduction.conf`: `Storage=volatile`, compressed,
  `RuntimeMaxUse=128M`. Alloy ships the journal to Loki.
- Extra data disks from `k3s_node_tuning_data_disks` (zvols attached by
  `pve_host_mounts`): ext4 with a label on first run, mounted
  `noatime,nofail,x-systemd.device-timeout=30s`. The mount point is made immutable
  (`chattr +i`) while unmounted, so an app fails instead of writing to the root disk
  when the disk is missing.
- `/etc/rancher/k3s/resolv.conf` with no search domain, for kubelet and containerd.
  `ansible/k3s-cluster/inventory.yml` points k3s at it (`resolv-conf`).
- `qemu-guest-agent` (enabled), needed for `qm guest exec` and host-driven fstrim,
  and `fstrim.timer`.
- `/etc/rancher/k3s/config.yaml.d/51-kubelet-image-gc.yaml`: image GC at 50% disk,
  down to 40%.

Only the node that holds `/var/lib/rancher/k3s/server/db/state.db` (the server):

- `/etc/rancher/k3s/config.yaml.d/50-kubelet-eviction.yaml`: hard eviction at
  `memory.available<1Gi` (plus k3s's default disk thresholds, which `eviction-hard`
  would otherwise drop), soft eviction at `1536Mi` with a 1 minute grace period.
- `k3s-kine-vacuum.timer` (monthly, `Persistent=true`) running
  `/usr/local/bin/k3s-kine-vacuum.sh`, which executes `PRAGMA incremental_vacuum;`
  against `state.db`.

The kubelet drop-ins and the resolv.conf only take effect at the next k3s restart;
the role does not restart k3s.

## Key variables

| Variable                                  | Default                                    |
| ----------------------------------------- | ------------------------------------------ |
| `k3s_node_tuning_root_commit_seconds`     | `60`                                       |
| `k3s_node_tuning_journal_runtime_max_use` | `128M`                                     |
| `k3s_node_tuning_data_disks`              | `[]` (list of `slot`, `label`, `path`)     |
| `k3s_node_tuning_eviction_hard`           | `1Gi`                                      |
| `k3s_node_tuning_eviction_soft`           | `1536Mi`                                   |
| `k3s_node_tuning_eviction_hard_disk`      | `imagefs.available<5%,nodefs.available<5%` |
| `k3s_node_tuning_image_gc_high`           | `50`                                       |
| `k3s_node_tuning_image_gc_low`            | `40`                                       |

`ansible/host_vars/vm-srv-k3s-13.yml` sets one data disk (`scsi1`, label
`uptime-kuma`, `/mnt/uptime-kuma-hdd`).

## Deploy

Runs in the `site.yml` play for `k3s_nodes`, after `common`.

```sh
cd ansible && ansible-playbook site.yml --limit k3s_nodes --tags k3s_node_tuning --check
cd ansible && ansible-playbook site.yml --limit k3s_nodes --tags k3s_node_tuning
```

Restart k3s one node at a time afterwards if a kubelet drop-in or the resolv.conf
changed (`systemctl restart k3s` on the server, `k3s-agent` on the agents).

## Verify

```sh
findmnt -no OPTIONS /                     # noatime,nodiscard,commit=60
ls /run/log/journal                       # journal is in RAM
systemctl is-active qemu-guest-agent
systemctl list-timers fstrim.timer k3s-kine-vacuum.timer
```

From the Proxmox host, `qm agent <vmid> ping` answers once the guest agent runs.
