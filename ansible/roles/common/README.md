# common

Base OS setup shared by every Ansible-managed host: hostname, base packages,
timezone, unattended upgrades and inotify limits. Holds no state.

## Hosts

Runs in `site.yml` on `nodes` (`rpi_nodes`, `app_nodes`, `dmz_nodes`, `rybbit_nodes`),
`k3s_nodes`, `rybbit_nodes`, `ai_nodes`, `media_acq_nodes`, `jellyfin_nodes`,
`nfs_nodes` and `atlantis_nodes`, always with the tag `common`.

```sh
cd ansible && ansible-playbook site.yml --limit <group> --tags common --check --diff  # dry run first
cd ansible && ansible-playbook site.yml --limit <group> --tags common
```

## What it sets

- Hostname from `inventory_hostname`, and the `127.0.1.1` line in `/etc/hosts`.
  cloud-init and Proxmox would rewrite that line on boot, so the role disables it:
  `/etc/cloud/cloud.cfg.d/99-ansible-etc-hosts.cfg`, the `127.0.1.1` line in
  `/etc/cloud/templates/hosts.debian.tmpl`, and `/etc/.pve-ignore.hosts` in LXCs.
- `common_packages` (`group_vars/all/common.yml`) installed; `common_absent_packages`
  purged, followed by `systemctl reset-failed`.
- Timezone `Europe/Berlin`.
- `chrony` instead of systemd-timesyncd, except in LXC guests, which share the host's clock.
- `unattended-upgrades` enabled via `/etc/apt/apt.conf.d/20auto-upgrades` (daily
  list update and upgrade, apt cache cleaned every 7 days).
- `/etc/apt/apt.conf.d/50unattended-upgrades`: an Ansible-managed
  `Origins-Pattern` block that adds the Raspberry Pi Foundation, Docker CE and
  Tailscale repositories to Debian and Debian-Security
  ([ADR-072](../../../docs/decisions/ADR-072-unattended-upgrades-third-party-origins.md)),
  and a `Package-Blacklist` block when `common_uu_package_blacklist` is set.
- With `common_apt_upgrade_time` set, a drop-in
  `/etc/systemd/system/apt-daily-upgrade.timer.d/time.conf` fixes the daily upgrade
  time with no random delay.
- With `common_uu_reboot_time` set, `/etc/apt/apt.conf.d/52homelab-reboot`: the host reboots
  at that time when an upgrade needs it. The k3s nodes use 00:20, 00:40 and 01:00.
- `fs.inotify.max_user_instances=512` and `fs.inotify.max_user_watches=1048576` in
  `/etc/sysctl.d/99-inotify.conf`, skipped in LXC guests (they inherit the host's).

## Variables

| Variable                      | Default | Set in                                                               |
| ----------------------------- | ------- | -------------------------------------------------------------------- |
| `common_packages`             | none    | `group_vars/all/common.yml`                                          |
| `common_absent_packages`      | `[]`    | `group_vars/dmz_proxies.yml`, `nfs_nodes.yml`, `media_acq_nodes.yml` |
| `common_uu_package_blacklist` | `[]`    | `group_vars/rpi_nodes.yml` (Docker packages on the DNS pair)         |
| `common_apt_upgrade_time`     | unset   | `host_vars/rpi-srv-01.yml`, `host_vars/rpi-srv-02.yml`               |
| `common_uu_reboot_time`       | unset   | `host_vars/vm-srv-k3s-11.yml`, `-12.yml`, `-13.yml`                  |

The two Pis upgrade at different fixed times so a package restart never takes
both DNS servers down at once.

## Verify

```sh
hostname; grep 127.0.1.1 /etc/hosts
cat /etc/apt/apt.conf.d/20auto-upgrades
systemctl list-timers apt-daily-upgrade.timer
tail /var/log/unattended-upgrades/unattended-upgrades.log
sysctl fs.inotify.max_user_watches
```
