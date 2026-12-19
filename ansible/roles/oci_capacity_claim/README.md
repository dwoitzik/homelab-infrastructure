# oci_capacity_claim

Creates the Oracle Always Free VM `oci-fra-01` as soon as Frankfurt has A1 capacity,
then configures the offsite Immich backup on it (ADR-091). Runs on `pve_hosts`.

Free-tier A1 capacity in eu-frankfurt-1 is often exhausted for weeks and frees up for
minutes at a time, so a person reacting to a notification is usually too late. This role
retries the launch every ten minutes instead.

## What a run does

`oci-capacity-claim.timer` (every 10 min) starts `/usr/local/sbin/oci-capacity-claim`:

1. Updates a checkout of `main` inside the Actions runner CT (`ct-srv-atlantis-01`) and
   runs `terraform plan` for `terraform/stacks/oracle` with the plan/apply toolbox image
   and the runner's env file. While neither the VM nor its data volume exists, each
   attempt uses the next availability domain. The data volume is created only after the
   instance, so a failed launch leaves nothing behind; if a volume does exist, its AD is
   kept (`availability_domain_index`).
2. Applies the plan only if every resource change is a create. A plan that would update,
   replace or destroy anything stops the run with an error. "Out of host capacity" ends
   the run quietly; the next tick tries again.
3. Waits until `oci-fra-01` is on the tailnet (looked up with `tailscale ip -4` on
   rpi-srv-02), then runs the `oci_restic_target` and `immich_offsite_backup` plays from
   `site.yml` with the drift check's Ansible venv, SSH key and vault password, and starts
   the first offsite backup.
4. Writes `/var/lib/oci-capacity-claim/done`, disables the timer and sends one ntfy
   message with the VM's tailnet address.

The plan file contains every Terraform variable, including the OCI API key; it only
exists inside the runner CT (`/opt/oci-capacity-claim`, root-only) and is deleted after
each attempt. Logs of the last attempt: `/var/lib/oci-capacity-claim/*.log` and
`journalctl -u oci-capacity-claim`.

## Deploy

```bash
cd ansible
ansible-playbook site.yml --limit pve_hosts --tags oci_capacity_claim
```

The role does not re-enable the timer once `done` exists.

## After the VM exists

Add `oci-fra-01 ansible_host=<tailnet address from the ntfy message>` under a
`[cloud_nodes]` group in `ansible/inventory.ini`, so `site.yml` and the drift check
cover it.

## Verify

```bash
systemctl list-timers oci-capacity-claim.timer
journalctl -u oci-capacity-claim --since -1h
cat /var/lib/node_exporter/textfile_collector/oci_capacity_claim.prom
```

`oci_capacity_claim_last_run_timestamp_seconds` advances on every attempt that ends
without an error; a failed attempt leaves the unit failed (`SystemdUnitFailed`).

## Dependencies

- `ansible_drift_check` on the same host: venv, collections, SSH key, vault password,
  ntfy topic file.
- `atlantis` on `ct-srv-atlantis-01`: toolbox image `atlantis-custom:toolbox` and
  `/opt/atlantis/terraform-runner.env` with `TF_VAR_oci_private_key_b64` and
  `TF_VAR_tailscale_authkey` (`vault_oci_terraform_private_key`,
  `vault_oci_tailscale_authkey`).
- The drift check key is in `ssh_public_keys` of `terraform/stacks/oracle`, so the first
  play can log in to the new VM.
