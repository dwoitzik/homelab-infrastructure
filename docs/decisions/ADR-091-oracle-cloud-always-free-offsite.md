# ADR-091: Oracle Cloud Always Free as the offsite location

**Date:** 2026-12-03
**Status:** Accepted. Tenancy guard rails applied 2026-12-03 (`terraform/stacks/oracle-bootstrap`);
VM and network applied through `terraform-apply.yml` (`terraform/stacks/oracle`).
**Relates to:** ADR-021 (PR-comment Terraform workflow), ADR-033 (public exposure allowlist),
REL-051/REL-052 (no working offsite copy)

## Context

Every copy of the Immich library is in the flat: the USB disk behind the NFS LXC and the
nightly snapshot on rpi-srv-02's SSD (`immich_library_backup`). A fire, theft or power
surge takes both. Paid object storage (R2, about 1 EUR a month for photos) was declined by
the owner; TeraBox has no API. Oracle Cloud's Always Free tier gives one Arm VM and 200 GB
of block storage at no cost, and the account cannot be charged unless it is upgraded to
Pay As You Go.

Oracle halved the Always Free Ampere A1 allowance in 2026 to the equivalent of 2 OCPU and
12 GB, and reclaims Always Free VMs that stay idle (95th percentile CPU below 20 % over
7 days, with network and memory thresholds).

## Decision

### 1. Two stacks, two identities

- `oracle-bootstrap` runs with the tenancy administrator's API key from `~/.oci/config`
  and is applied by hand. It creates the `homelab` compartment, an API-only user and group
  `homelab-terraform` (no console password, no auth tokens), a policy granting that group
  `manage all-resources` in the compartment and nothing else, a compartment quota, and a
  budget.
- `oracle` runs in `terraform-apply.yml` like the other stacks, as `homelab-terraform`. Its
  private key lives in Ansible Vault (`vault_oci_terraform_private_key`) and reaches the
  runner base64-encoded through `terraform-runner.env`.

The runner never holds a key that can change IAM, quotas or budgets. The workflows refuse
`-d oracle-bootstrap`. After the bootstrap the administrator's API key is deleted from the
console; re-running the bootstrap means adding a fresh admin key for the session.

### 2. Cost guard rails enforced by OCI, not by review

OCI has no hard spending cap; budgets only alert. Quotas are the hard stop, at two levels:

- The compartment quota zeroes every compute and block-storage quota in `homelab` and then
  allows exactly the free allowance: 2 A1 OCPUs, 12 GB A1 memory, 200 GB of block storage,
  two volumes. A plan that asks for more fails at apply.
- A tenancy quota (`tenancy-always-free-only`) zeroes every quota family OCI offers (the
  list is read from the Limits API on each plan, so new services show up as a diff),
  except identity, compartments, networking and notifications, and sets the same A1 and
  block-storage allowance tenancy-wide. Console clicks in any compartment hit it too.
  Verified by uploading one byte to Object Storage, whose service limit is unlimited:
  rejected with `StorageQuotaExceeded` by this policy.

What quotas cannot cap is outbound traffic, free up to 10 TB a month; this setup only sends
data out on a restore. The budget (1 EUR, tenancy-wide) mails on any actual spend and on a
forecast overrun.

### 3. Tailnet-only access

The security list opens UDP 41641 (WireGuard) and ICMP fragmentation-needed only. There is
no public SSH. cloud-init joins Headscale with a single-use pre-auth key tagged
`tag:cloud`. The ACL names `tag:cloud` as an owner-assignable tag but never as a source, so
the VM answers admin devices and cannot open a connection into the homelab. A compromised
cloud VM is therefore not a foothold at home.

### 4. Photos are encrypted before they leave

The offsite copy is a restic repository on the 150 GB data volume, pushed from rpi-srv-02
over the tailnet. restic encrypts on the Pi; Oracle stores ciphertext only. The restic
password is in Ansible Vault and must also be kept outside the homelab, or the copy is
useless after the disaster it exists for.

## Consequences

- One offsite copy at zero cost, with the bill capped by quota rather than by discipline.
- Idle reclaim stops the VM; it does not delete volumes. Monitoring of the backup job
  (age of the last successful snapshot) catches it, and the VM is started again. Nothing
  is done to fake load.
- Oracle can change the free tier or close the account. The home copies are unaffected;
  the offsite copy would be rebuilt elsewhere.
- Arm only: x86-only game servers (Enshrouded) cannot move here.
- Free-tier A1 capacity in eu-frankfurt-1 can be exhausted for long stretches: the first
  launch failed 30 times over five hours with `Out of host capacity` in every availability
  domain, and moving to Pay As You Go needs a card hold the owner did not want. A
  notify-only watcher on GitHub Actions was too slow (scheduled runs arrived every four to
  six hours and capacity frees up for minutes). `oci-capacity-claim` on the Proxmox host
  therefore retries the apply of `terraform/stacks/oracle` every ten minutes, rotating the
  availability domain, and runs the first Ansible play once the VM is on the tailnet
  (`ansible/roles/oci_capacity_claim`). It applies a plan only if every change is a create,
  which is the guard in place of the `terraform-apply` environment approval for this one
  stack; the code it applies is reviewed and merged first. The `capacity-watch` identity
  that served the old watcher is removed from `oracle-bootstrap` and goes away at the next
  admin apply of that stack.
