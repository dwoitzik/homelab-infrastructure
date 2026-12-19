# oracle

The Oracle Cloud Always Free VM `oci-fra-01` (2 OCPU / 12 GB Arm, Ubuntu 24.04) and its
network, in the `homelab` compartment (ADR-091). Applied through the PR-comment workflow
(`atlantis plan -d oracle`) as the compartment-scoped `homelab-terraform` user created by
`../oracle-bootstrap`.

- Network: one VCN with a single public subnet, internet gateway, security list allowing UDP 41641 and
  ICMP fragmentation-needed only. No public SSH.
- VM: joins Headscale at first boot with `tailscale_authkey` (single-use, `tag:cloud`,
  Ansible Vault `vault_oci_tailscale_authkey`). Configured afterwards by Ansible over the
  tailnet (`cloud_nodes` in the inventory).
- Data volume: 150 GB at `/dev/oracleoci/oraclevdb`, the restic repository for the
  offsite photo copy.

The quota from `../oracle-bootstrap` caps the compartment at the free allowance: a larger
shape or more storage fails at apply.

## Rebuild

`metadata` and the image are ignored after creation, so the VM is only rebuilt on purpose:

1. `headscale preauthkeys create -u 1 --tags tag:cloud -e 24h`, store it as
   `vault_oci_tailscale_authkey`, re-run the `atlantis` role.
2. Remove the old node from Headscale.
3. Plan/apply with `-replace=oci_core_instance.oci_fra_01` (temporarily, via a local
   plan with the `homelab-terraform` key, or a PR that adds a `replace_triggered_by`).
4. Re-run the Ansible play for `cloud_nodes`. The data volume survives a VM rebuild.

## Out of host capacity

A1 capacity runs out per availability domain and often for weeks. The first launch is
not applied by hand: `oci-capacity-claim` on the Proxmox host retries the apply every ten
minutes, rotating `availability_domain_index`, and only applies create-only plans
(`ansible/roles/oci_capacity_claim`). Once the instance exists it stops, so later changes
go through the normal PR plan/apply.
