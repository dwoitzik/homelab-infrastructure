# =============================================================================
# Proxmox host-level config -- docs/IAC-GAPS.md item 6.
#
# Research spike result (2026-07-07): the bpg/proxmox provider's actual
# resource coverage for /etc/pve/*.cfg is much better than assumed when
# IAC-GAPS.md was first written -- checked via `terraform providers
# schema -json` against the version already pinned in this stack, not
# guessed from documentation.
#
# Covered here:
# - datacenter.cfg's keyboard layout -- single low-stakes cluster-wide
#   setting, no credentials involved.
# - local-zfs (storage.cfg's zfspool stanza) USED to be covered here too, but
#   that storage no longer exists post-2026-08-13 disaster recovery -- see
#   the note further down in this file, right above where the resource used
#   to be.
#
# Deliberately NOT covered here, with reasons:
# - local-pbs (storage.cfg's pbs stanza): the provider's
#   proxmox_virtual_environment_storage_pbs resource exists and covers
#   every field storage.cfg shows (datastore/server/fingerprint/content/
#   username) -- but PBS storage auth is a password Proxmox keeps
#   separately in /etc/pve/priv/storage/local-pbs.pw, root-only, not in
#   the plaintext storage.cfg and not currently in this repo's Ansible
#   Vault at all. Wiring that in properly (extract, store in Vault,
#   thread through as a Terraform variable) is a real task of its own,
#   not something to rush through in the same pass as the safe wins
#   above -- flagged as a separate follow-up, not silently skipped.
# - jobs.cfg's vzdump backup job (REL-063's `exclude 9000` fix): the
#   provider's proxmox_backup_job resource exists, but its schema only
#   supports `all` (every guest) XOR an explicit `vmid` include-list --
#   there's no equivalent to jobs.cfg's actual live shape (`all 1` +
#   `exclude 9000`). Modeling this in Terraform today would mean
#   switching to an explicit vmid list of every guest except 9000 --
#   which silently stops backing up any FUTURE guest added without also
#   remembering to update this list. That trades a small "no IaC trail"
#   gap for a worse, silent backup-coverage regression -- exactly the
#   failure class this session already hit twice (REL-019, REL-057b).
#   Recommendation: leave this one as a documented manual runbook step
#   in DISASTER-RECOVERY.md, not a Terraform resource, until the
#   provider supports all+exclude directly.
#
# Merged 2026-07-07 (PR #337) with the import{} blocks below already clean
# (2 to import, 0 to change) -- but the actual `terraform apply` that
# performs the import hasn't run yet. Pending explicit per-project
# authorization before applying.
# =============================================================================

# 2026-08-13 disaster recovery: the proxmox_storage_zfspool.local_zfs resource
# that used to live here modeled the host's old ZFS root pool ("local-zfs",
# zpool rpool/data). That pool doesn't exist anymore -- the boot/VM-image
# storage was migrated to LVM-thin ("local-lvm", VG pve / thin pool data) to
# fix a documented write-amplification/host-freeze failure mode (ZFS + etcd +
# a DRAM-less NVMe SSD; see docs/compute-nodes.md and
# /root/phase1/LEDGER.md Entries 18-21). This resource was removed rather
# than repointed at local-lvm: local-lvm is Proxmox's own default storage
# (auto-created, not a custom pool the way rpool/data was), consistent with
# how this file never modeled "local"/"media"/"local-pbs" either -- only
# custom-provisioned storage gets a Terraform resource here. This block was
# never actually applied (see the note above -- pending authorization before
# this disaster), so removing it doesn't require any `terraform state rm`.

resource "proxmox_cluster_options" "datacenter" {
  keyboard = "de"
}

# Every LXC without its own search domain inherits this one. With woitzik.dev, a
# failed external lookup was retried under it and AdGuard's *.woitzik.dev rewrite
# answered with Traefik's IP. home.arpa never resolves.
resource "proxmox_virtual_environment_dns" "pve_mgmt_01" {
  node_name = local.target_node
  domain    = "home.arpa"
  servers   = ["10.0.20.5"]
}
