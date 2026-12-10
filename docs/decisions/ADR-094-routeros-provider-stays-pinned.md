# ADR-094: The unmaintained RouterOS provider stays pinned at 1.99.1

**Date:** 2026-12-10
**Status:** Accepted, applied
**Relates to:** ADR-021 (PR-comment Terraform workflows), `terraform/stacks/network`

## Context

`terraform/stacks/network` manages the RB5009 (firewall, NAT, VLANs, DHCP, DNS, queues, netwatch;
104 resource blocks of 33 `routeros_*` types) through `terraform-routeros/routeros`,
pinned exactly to 1.99.1 in `providers.tf` and the lock file. The nightly
`terraform-drift.yml` job also runs `terraform init` with it for
`scripts/check-routeros-unmanaged-rules.py`.

Upstream state, checked on 2026-12-10:

- Last release v1.99.1 on 2026-03-08, last commit on `main` 2026-03-16. The repository
  is not archived.
- Issue #1020 "Abandoned?" has been open since 2026-10-10 with no maintainer answer.
- A contributor keeps a fork (`the-maldridge/terraform-provider-routeros`, branches per
  RouterOS release) but publishes no release and no registry build; using it means
  building the binary and a CLI override.
- No other provider for RouterOS is published on the Terraform Registry.

The risks are real but none has happened yet: a RouterOS upgrade that changes a REST
field the provider reads, a bug nobody will fix, dependency CVEs in the provider
binary, and an abandoned registry namespace that could one day publish a release nobody
reviewed.

## Decision

Stay on 1.99.1, pinned exactly, and do not fork now. A new upstream release is never
auto-merged. Move to a fork only when one of the triggers below fires.

## Reasons

- 1.99.1 works against the router today: every PR plan and the nightly drift run
  initialise it and read the full state.
- A fork has a fixed cost (signing key, release pipeline, registry namespace or a
  filesystem mirror on the self-hosted runner) and buys nothing until something breaks.
- Migrating to Ansible `community.routeros` or scripts would give up plan/apply review
  and state for the firewall, which is what ADR-021's gate is built on.
- Renovate already watches the provider, so a revived upstream shows up as a PR without
  anyone having to remember to look.

## Trade-offs

- No fixes for provider bugs; any workaround has to live in the stack.
- RouterOS upgrades on the router carry more risk: a REST change can break plan for the
  whole stack, and the fix would then be a fork under time pressure.
- The binary keeps whatever Go dependency versions it was built with.

## Consequences

- `renovate.json` has a rule for `terraform-routeros/routeros`: never auto-merged,
  label `routeros-provider` (the terraform dev-tooling rule would otherwise auto-merge
  minor and patch releases after the soak).
- Triggers to fork: a RouterOS upgrade breaks `atlantis plan -d network` or the drift
  job; a resource or field the stack needs is missing; a provider CVE that matters for a
  binary that only talks to the router over the management VLAN. Then build from
  `v1.99.1` (or the maldridge fork's matching RouterOS branch), keep the source address,
  and serve it to the runner through a `provider_installation` filesystem mirror.
- Before upgrading RouterOS: run a plan on a no-op PR right after the upgrade and keep
  the previous RouterOS package for a downgrade if the plan fails.
- Revisit when upstream answers #1020, or a maintained fork publishes signed releases.
