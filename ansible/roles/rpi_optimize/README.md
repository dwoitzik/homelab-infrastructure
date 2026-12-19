# rpi_optimize

Base tuning for the two Raspberry Pi 4B edge nodes: SD-card wear reduction, headless
power settings, hardware watchdog, SSH brute-force protection, a host firewall, a local
config backup and a DNS health check that alerts without the cluster's monitoring.
The Pis are DNS/edge only, not k3s members
([ADR-017](../../../docs/decisions/ADR-017-rpi-role.md)).

## Hosts and deploy

First role of the `rpi_nodes` play in `site.yml` ("Provision HA Core Services &
Gateway").

```sh
cd ansible && ansible-playbook site.yml --limit rpi_nodes --tags rpi_optimize --check
cd ansible && ansible-playbook site.yml --limit rpi_nodes --tags rpi_optimize
```

Extra tags inside the role: `hostfw` (firewall only), `rpi_eeprom` (boot order only),
`rpi_bluetooth`. Run one Pi at a time (`--limit rpi-srv-01`) when a change could cut
DNS.

`config.txt` changes notify a reboot handler that only reboots when
`rpi_optimize_reboot: true`; otherwise reboot by hand.

## What it sets up

- Swap and logs: removes `dphys-swapfile` and `zram-tools` (the OS zram swap stays),
  installs `log2ram` from the Azlux repo.
- Removes a dormant k3s agent install if present (unit, binaries, `/etc/rancher`,
  `/var/lib/rancher`, `/var/lib/kubelet`, `/var/lib/cni`); refuses while k3s mounts are
  still active.
- `config.txt` (`/boot/firmware/config.txt` or `/boot/config.txt`):
  `dtoverlay=disable-wifi`, `gpu_mem=16`, `hdmi_blanking=2`, `dtparam=watchdog=on`, and
  `dtoverlay=disable-bt` unless `rpi_optimize_disable_bluetooth: false`.
- Kernel command line: `usb-storage.quirks=` from `rpi_optimize_usb_storage_quirks`.
- Cloud-init seed on the boot partition (`user-data`) gets this host's name.
- Data SSD mounted from `rpi_optimize_ssd_mount` (ext4, `noatime,nofail`).
- EEPROM `BOOT_ORDER` set from `rpi_optimize_eeprom_boot_order` with
  `rpi-eeprom-config --apply`; flashed at the next reboot, so the task reports a change
  until then.
- CPU governor `ondemand` via `cpufrequtils`.
- systemd hardware watchdog: `RuntimeWatchdogSec=15s`, `RebootWatchdogSec=10min`.
- fail2ban `sshd` jail (5 failures in 10 min, 1 h ban; the k3s nodes are in
  `ignoreip`).
- `backup-rpi-configs.timer` (daily 02:30): `/usr/local/bin/backup-rpi-configs.sh`
  tars `/opt/adguardhome/conf` and `/opt/unbound` to `/opt/backups/configs-<stamp>.tar.gz`
  and keeps the newest 14.
- `dns-healthcheck.timer` (every 2 min): `/usr/local/bin/dns-healthcheck.sh` queries
  AdGuard on port 53 and Unbound on 5335 locally and posts to Discord only when the
  state changes (`/var/lib/dns-healthcheck.state`).
- Host firewall: `/etc/nftables-hostfw.conf` with its own `inet hostfw` table, loaded by
  `hostfw.service`. Input policy drop; allows loopback, established, ICMP, SSH, DNS
  53 tcp/udp, 3001, 80/443, tailscale 41641/udp and VRRP, plus
  `rpi_optimize_hostfw_extra_rules`. It does not touch Docker's tables; bridge-mode
  container ports are DNATed by Docker before this chain sees them and are not
  filtered here.
- LED timers: `leds-off.timer` (22:00) and `leds-on.timer` (06:00).

## Variables

| Variable                          | Default | Notes                                             |
| --------------------------------- | ------- | ------------------------------------------------- |
| `rpi_optimize_reboot`             | `false` | Reboot automatically after `config.txt` changes   |
| `rpi_optimize_disable_bluetooth`  | `true`  | `false` on rpi-srv-02 (Matter BLE, ADR-090)       |
| `rpi_optimize_usb_storage_quirks` | `[]`    | `VID:PID:flags`, e.g. `152d:0583:u` disables UAS  |
| `rpi_optimize_eeprom_boot_order`  | `""`    | Empty leaves the EEPROM alone                     |
| `rpi_optimize_ssd_mount`          | `{}`    | `{uuid, path}`                                    |
| `rpi_optimize_hostfw_extra_rules` | `[]`    | Extra nft accept rules for the input chain        |

Host overrides for rpi-srv-02 (SSD boot, SSD mount, extra firewall rules for the
standby services, Thread/Matter and Home Assistant) are in
`ansible/host_vars/rpi-srv-02.yml`; the boot setup is described in
[rpi-srv-02-ssd-boot.md](../../../docs/runbooks/rpi-srv-02-ssd-boot.md).

## Verify

```sh
nft list table inet hostfw
systemctl list-timers backup-rpi-configs.timer dns-healthcheck.timer
fail2ban-client status sshd
rpi-eeprom-config | grep BOOT_ORDER
```

## Restore

The local snapshots in `/opt/backups/` hold the AdGuard and Unbound config; extract one
with `tar -xzf <file> -C /`. Both configs are also templated by the `adguard` and
`unbound` roles, so re-running those restores the managed state.

## Dependencies

Vault (`group_vars/all/vault.yml`): `rpi_optimize_discord_webhook_url`.
