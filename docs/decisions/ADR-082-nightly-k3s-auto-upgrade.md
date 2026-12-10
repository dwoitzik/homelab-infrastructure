# ADR-082: Nightly k3s upgrades from the Proxmox host, with snapshot rollback

## Status

Accepted, 2026-11-17.

## Context

The cluster sat on an end-of-life k3s minor for months because every upgrade was a
manual session: snapshot the VMs, swap the binary on the server, drain and upgrade each
agent, check everything, clean up. The first manual run (1.31 to 1.34, see ADR-080 and
`docs/runbooks/k3s-upgrade.md`) took most of a day and paged the owner several times.

The owner asked for upgrades to happen on their own at night and to undo themselves if
anything breaks.

Constraints found on the way:

- The Proxmox host cannot reach the k3s VMs over the network (VLAN firewall), but all
  three run the QEMU guest agent, so `qm guest exec` gives the host a command channel
  that does not depend on the cluster network or SSH.
- Proxmox snapshots are instant and roll back in under a minute; a PBS restore takes far
  longer. The PBS backup runs daily at 03:00 (since #1289) and Velero's daily backup at
  05:00 UTC (06:00 CET).
- A node must not be drained while its pinned local-path pods would become unavailable
  for longer than the kubelet restart, and two nodes must never be down together.

## Decision

An Ansible role, `k3s_auto_upgrade`, installs `/usr/local/sbin/k3s-auto-upgrade` and a
systemd timer (06:00 UTC, after the 03:00 PBS backup and the 05:00 UTC Velero daily-backup, which takes about 20 minutes since Velero 1.17; see the amendment below) on the Proxmox host. Each run:

1. Reads the wanted version from `ansible/k3s-cluster/inventory.yml` on `main` and the
   running version through the guest agent. Nothing to do: exit.
2. Refuses anything but a single minor step forward, and runs only on nights with a
   successful PBS backup in the last six hours and no Velero backup in progress.
   Skips with a notification while a snapshot from an earlier failed attempt at the
   same version still exists (see the role README).
3. Checks the cluster is healthy first, then takes a disk snapshot of all three VMs and
   adds an Alertmanager silence for the expected maintenance alerts.
4. Upgrades the server, then each agent (drain of movable pods only, binary swap with
   checksum, uncordon), running the full health check after every node: all nodes
   Ready, no serving pod unready, ingress through Traefik answering repeatedly, every
   ExternalSecret synced.
5. On any failure, stops all three VMs, rolls them back to the snapshot and starts them
   server first. The rollback also restores Alertmanager's volume to before the silence
   existed, so once the API answers the script adds the silence again (retrying while
   Alertmanager starts), then checks health, expires the new silence and sends one ntfy
   message with the result.
6. On success, deletes the snapshots and expires the silence, and only logs. Expiring
   tolerates a silence that no longer exists. ntfy is used for failures, skips and
   rollbacks only, so a healthy night sends nothing. Any other non-zero exit sends a
   generic failure message from an exit trap.

Renovate tracks the pin: patch releases merge themselves after a week, minor releases
come as one PR per minor and need a manual merge. A merge is the approval; the timer
does the rest.

`--dry-run`, `--check` and `--drill` (snapshot, roll straight back, re-silence, verify)
make the script testable without upgrading anything.

After a rollback all three VMs start at once, so pods that can only run on one node
(local-path volumes, DaemonSets) must not lose that node to movable pods; ADR-083 gives
them a priority class that lets the scheduler preempt movable pods instead.

## Consequences

- Upgrades happen at most once a night, only after a successful PBS backup, and never
  during a backup.
- A rollback restores the VMs to the moment before the upgrade, so writes made inside the
  VMs during the window (minutes, at 07:00) are lost. Application data on NFS and on the
  archive pool is outside these disks and unaffected.
- Proxmox host packages stay manual: if the host itself breaks, nothing can roll it back
  at night.
- The orchestrator depends on the guest agent; if it stops answering, the run fails
  before changing anything, or the rollback reports that it needs attention.

## Amendment (2026-12-10)

Context said the PBS backup runs on odd days at 03:00, and Consequences that upgrades
happen at most every other night. Since #1289 the PBS job runs daily
(`pbs_vzdump_schedule: "*-*-* 03:00:00"`, matching `/etc/pve/jobs.cfg` on the host), so
any night with a successful backup qualifies. Both corrected in place.

The timer was set to a local 07:00 while Velero's daily-backup runs at 05:00 UTC,
which is 06:00 CET but 07:00 CEST. In summer the upgrade's "no Velero backup in
progress" check would race the backup's start, and a k3s restart could cut into
the backup. The timer now runs at `06:00 UTC`: 07:00 CET as before, 08:00 CEST in
summer, always one hour after the backup starts (it takes about 25 minutes).
