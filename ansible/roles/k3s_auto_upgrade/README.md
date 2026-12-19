# k3s_auto_upgrade

Nightly k3s upgrade orchestrated from the Proxmox host, with automatic rollback
(ADR-082). Runs on `pve_hosts`.

- `/usr/local/sbin/k3s-auto-upgrade`: upgrades the cluster to the `k3s_version` pinned in
  `ansible/k3s-cluster/inventory.yml` on `main`, one node at a time, through the QEMU
  guest agent (`qm guest exec`). Snapshots all k3s VMs first; any failed check rolls all
  of them back.
- `k3s-auto-upgrade.timer`: daily at 06:00 UTC (07:00 CET, 08:00 CEST), one hour after the 05:00 UTC Velero daily-backup and after the 03:00 PBS run; the run exits early unless there was a
  successful PBS backup in the last six hours (odd days) and no Velero backup is running.
- Notifications go to the ntfy topic used by the other host checks, only for skips,
  rollbacks and failures. Successful upgrades and drills only write to the log. Any
  non-zero exit that did not send its own message (including a stop by systemd's
  `TimeoutStartSec`) sends "k3s upgrade run FAILED" with the last log line.
- Log: `/var/log/k3s-auto-upgrade.log`.

## Manual use

```sh
k3s-auto-upgrade --check            # health checks only
k3s-auto-upgrade --dry-run --force  # show what a run would do now
k3s-auto-upgrade --drill            # snapshot, roll back, verify (about 5 min of cluster downtime)
k3s-auto-upgrade --force            # upgrade now, outside the backup-night gate
```

## Bumping k3s

Renovate opens the PR for the pin. Patch releases merge after a week; minor releases
need a manual merge, one minor per PR. The next eligible night does the rollout.

## After a failed upgrade

A rollback rewinds every in-cluster database to the snapshot. The Authelia Postgres
standby on rpi-srv-02 has already received the newer WAL, so it stops replaying
("record with incorrect prev-link") and `AutheliaPostgresStandbyNotStreaming` fires
30 minutes later. Reseed it as in `docs/runbooks/failover-authelia-postgres.md`.

Every `qm guest exec` is retried up to five times, 15 s apart, when the guest agent
does not answer its ping: in that case the command never started. A failing command
or check is not retried.

A rollback keeps the snapshots `auto-k3s-<version>` (`-drill` suffix for drills) on
VMs 211, 212 and 213 for inspection. While a snapshot with that name exists on any of
them, every run skips that version with a "k3s upgrade skipped" notification and exits
non-zero: a version that failed once is not retried blindly every night, and the
evidence is not deleted. The snapshots grow in the LVM thin pool while they exist, so
do not leave them for long.

To clear it, find out why the upgrade failed (`/var/log/k3s-auto-upgrade.log`), then
either delete the snapshots so the next eligible night retries the same version:

```sh
for id in 211 212 213; do qm delsnapshot "$id" auto-k3s-v1-35-10-k3s1; done
```

or pin a newer version, which gets its own snapshot name, and delete the old snapshots
the same way. `qm listsnapshot <vmid>` shows what is left.
