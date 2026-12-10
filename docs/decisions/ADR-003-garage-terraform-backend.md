# ADR-003: Garage as self-hosted Terraform state backend

**Date:** 2026-04 (Original), 2026-05 (Updated)
**Status:** Accepted

## Context

Terraform requires a state backend to store the current state of managed infrastructure. We migrated from Minio to Garage for better integration with the K3s cluster.

The primary requirements remain:

- State must be accessible from Atlantis running in Kubernetes
- State must be accessible from developer machines for emergency local runs
- No external SaaS dependency
- State locking to prevent concurrent applies

## Decision

Deploy Garage in the `apps` namespace as an S3-compatible object storage backend. Configure the Terraform S3 backend provider to point at the internal Garage service.

```hcl
backend "s3" {
  bucket = "terraform-state"
  key    = "network/terraform.tfstate"
  region = "homelab"
  endpoints = {
    s3 = "https://s3.woitzik.dev"
  }
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
  skip_requesting_account_id  = true
  skip_s3_checksum            = true
  use_path_style              = true
}
```

## Reasons

**S3-compatible API:** Garage implements the S3 API and handles global aliases and keys efficiently.
**Kubernetes Native:** Running Garage inside the cluster provides better service discovery and lifecycle management via ArgoCD.
**State locking:** not provided by this backend, see the amendment below.

## Consequences

Buckets are managed via the `garage` CLI. The `terraform-state` bucket stores state for all stacks.
Note: If state becomes corrupted or lost during migration, resources must be re-imported into a fresh bucket using the `import` blocks listed in `TERRAFORM_IMPORT.md`, applied through the PR-comment workflow (ADR-021).

## Amendment (2026-12-10): no backend state lock

The earlier claim that S3 object locking covers state locking was wrong. The backend
has no `dynamodb_table` and no `use_lockfile`, so Terraform takes no lock at all.

`use_lockfile` needs the store to honour `If-None-Match: *` on `PutObject`. Garage
v2.5.0 does not: two conditional PUTs to the same key both returned 200 and the second
overwrote the first, and two `terraform plan` runs against a scratch state key with
`use_lockfile = true` both succeeded while an apply held the "lock". Enabling it would
only look like locking, so it stays off. Garage has no DynamoDB API either.

Concurrent runs are prevented in CI instead: `terraform-apply.yml` runs in a
`terraform-apply-<stack>` concurrency group without cancel-in-progress, and all plan
and apply jobs share the single self-hosted runner. The network and proxmox stacks are
never applied locally (ADR-021). Revisit when Garage supports conditional writes.

The Decision's endpoint was the in-cluster `http://garage.apps.svc.cluster.local:3900`;
every stack uses `https://s3.woitzik.dev`, and the snippet above now shows that.
