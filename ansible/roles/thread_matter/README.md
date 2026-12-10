# thread_matter

Thread border router (OTBR) and Matter server for Home Assistant on `rpi-srv-02`.
Decision and trade-offs: ADR-090. Day-to-day and first-time setup:
`docs/runbooks/thread-matter-setup.md`.

## What it deploys

| Piece                                                          | Where                                                                               | Runs                                                           |
| -------------------------------------------------------------- | ----------------------------------------------------------------------------------- | -------------------------------------------------------------- |
| Matter server (`ghcr.io/matter-js/matterjs-server`)            | `/opt/thread-matter/matter-server`, state in `/mnt/ssd/thread-matter/matter-server` | always (`restart: unless-stopped`)                             |
| OTBR (`openthread/border-router`)                              | `/opt/thread-matter/otbr`, state in `/mnt/ssd/thread-matter/otbr`                   | `otbr.service`, only with the radio plugged in **and** flashed |
| udev rule `99-thread-rcp.rules`                                | `/dev/thread_rcp` for the CP2102N (10c4:ea60), ModemManager ignore, autosuspend off | starts `otbr.service` on plug-in                               |
| RCP firmware                                                   | `/opt/thread-matter/firmware/` (sha256-checked download)                            |                                                                |
| `local/universal-silabs-flasher` image                         | built from the pinned `python` slim base + pinned release                           | only inside `thread-rcp-flash`                                 |
| `thread-rcp-flash`, `thread-network-form`, `matter-commission` | `/usr/local/sbin`                                                                   | by hand                                                        |

Ports, all on `10.0.20.3`: Matter websocket 5580, OTBR REST 8091, OTBR web UI 8090 on
loopback only. The host firewall rules live in `ansible/host_vars/rpi-srv-02.yml`
(`rpi_optimize_hostfw_extra_rules`): 5580/8091 from the k3s nodes only, mDNS on `eth0`,
everything from `wpan0`.

The role also masks `avahi-daemon` (OpenThread and the Matter server bring their own
mDNS) and starts BlueZ when the onboard adapter exists. The adapter itself is switched on
by `rpi_optimize_disable_bluetooth: false` plus a reboot; until then the Matter server
runs without BLE and `matter-commission` refuses to start.

## Gating of the OTBR

`otbr.service` has `BindsTo=dev-thread_rcp.device` and
`ConditionPathExists=/etc/thread-matter/rcp-flashed`. Before the stick exists nothing
starts. With a stick that still runs Zigbee firmware the condition fails silently.
`thread-rcp-flash` writes the marker only after `universal-silabs-flasher probe` sees a
Spinel (OpenThread RCP) application, then starts the service. Docker's restart policy
is off for this container; systemd restarts it on failure, at most five times in 30
minutes.

## Run

From a fresh detached worktree at `origin/main`, check mode first:

```bash
cd ansible
ansible-playbook site.yml --limit rpi-srv-02 --tags thread_matter --check --diff
ansible-playbook site.yml --limit rpi-srv-02 --tags thread_matter
# host firewall changes (rpi_optimize):
ansible-playbook site.yml --limit rpi-srv-02 --tags hostfw --check --diff
```

## Checks

```bash
docker inspect --format '{{.State.Health.Status}}' matter-server     # healthy
curl -s http://10.0.20.3:5580/health                                 # from a k3s node
docker exec -i matter-server node /tools/matter-command.mjs </dev/null # server_info
systemctl status otbr.service                                        # inactive until the radio is flashed
```

## Restore

The Matter server's directory holds the fabric's root certificate and every node's
credentials. Without it every device has to be factory-reset and commissioned again.

`thread-matter-backup.timer` (04:30) pauses the Matter server for the copy and writes
`thread-matter-<timestamp>.tar.gz` with both state directories (`matter-server/`,
`otbr/`) to the `thread-matter-backup` PVC (nfs-client, mounted at
`/mnt/thread-matter-backup`, keeps 14). Velero's `daily-backup` and `daily-offsite`
take the PVC through the holder pod in `kubernetes/apps/home-assistant`.
`ThreadMatterBackupStale` fires when the newest archive is older than 36 hours. The
archives are not encrypted beyond Velero's repository encryption; the NFS copy is mode
`0600`, root-owned.

To restore: take the newest archive from the PVC
(`/nfs-data/k8s-general/apps/thread-matter-backup` on `ct-srv-nfs-01`, or a Velero
restore of the PVC), stop `matter-server` and `otbr.service`, unpack it into
`/mnt/ssd/thread-matter` (`tar -xzpf <archive> -C /mnt/ssd/thread-matter`; the Matter
directory must stay owner `1000:1000`, mode `0700`), start both again.
The OTBR's directory holds the Thread dataset; Home Assistant also keeps a copy under
Settings > Thread, which `thread-network-form` does not overwrite once a network exists.

## Upgrades

Renovate groups the three image pins and the flasher release into one PR, never
auto-merged. Before merging:

- **Matter server:** its `min_supported_schema_version` must not exceed the schema of
  Home Assistant's `matter-python-client` (HA 2026.7: schema 11; server 1.6.1 serves 15
  and accepts 11 and up). The server's release notes state schema changes.
- **OTBR:** the staged RCP firmware must still be accepted (Spinel RCP API 11 in the
  2.7.2.0 build; the host refuses an RCP older than its `SPINEL_MIN_HOST_SUPPORTED_RCP_API_VERSION`).
- Then run the role; `otbr.service` restarts itself through the handler.
