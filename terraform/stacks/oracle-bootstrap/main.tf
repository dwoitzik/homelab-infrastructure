# Everything the homelab runs on Oracle Cloud lives in this one compartment.
# The Terraform identity used by CI can manage resources inside it and
# nothing outside it.
resource "oci_identity_compartment" "homelab" {
  compartment_id = var.tenancy_ocid
  name           = "homelab"
  description    = "Homelab offsite resources, managed by terraform/stacks/oracle"
  enable_delete  = true
}

resource "oci_identity_group" "terraform" {
  compartment_id = var.tenancy_ocid
  name           = "homelab-terraform"
  description    = "API-only identity for terraform/stacks/oracle"
}

resource "oci_identity_user" "terraform" {
  compartment_id = var.tenancy_ocid
  name           = "homelab-terraform"
  description    = "API-only identity for terraform/stacks/oracle"
  email          = "homelab-terraform@example.com"
}

# API key only: no console password, auth tokens, SMTP or customer secret keys.
resource "oci_identity_user_capabilities_management" "terraform" {
  user_id                      = oci_identity_user.terraform.id
  can_use_api_keys             = true
  can_use_auth_tokens          = false
  can_use_console_password     = false
  can_use_customer_secret_keys = false
  can_use_smtp_credentials     = false
}

resource "oci_identity_user_group_membership" "terraform" {
  group_id = oci_identity_group.terraform.id
  user_id  = oci_identity_user.terraform.id
}

# Public half only; the private key is in Ansible Vault (vault_oci_terraform_private_key).
resource "oci_identity_api_key" "terraform" {
  user_id   = oci_identity_user.terraform.id
  key_value = file("${path.module}/homelab-terraform.pub.pem")
}

resource "oci_identity_policy" "terraform" {
  compartment_id = var.tenancy_ocid
  name           = "homelab-terraform"
  description    = "Scope the homelab Terraform identity to the homelab compartment"
  statements = [
    "Allow group ${oci_identity_group.terraform.name} to manage all-resources in compartment ${oci_identity_compartment.homelab.name}",
  ]
}

# Hard ceiling at the Always Free allowance, enforced by OCI itself: a
# Terraform mistake or a leaked key cannot create anything billable in the
# compartment, whatever the account type becomes later.
resource "oci_limits_quota" "always_free" {
  compartment_id = var.tenancy_ocid
  name           = "homelab-always-free"
  description    = "Keep the homelab compartment inside the Always Free allowance"
  statements = [
    "zero compute-core quotas in compartment ${oci_identity_compartment.homelab.name}",
    "set compute-core quota standard-a1-core-count to 2 in compartment ${oci_identity_compartment.homelab.name}",
    "set compute-core quota standard-a1-core-regional-count to 2 in compartment ${oci_identity_compartment.homelab.name}",
    "zero compute-memory quotas in compartment ${oci_identity_compartment.homelab.name}",
    "set compute-memory quota standard-a1-memory-count to 12 in compartment ${oci_identity_compartment.homelab.name}",
    "set compute-memory quota standard-a1-memory-regional-count to 12 in compartment ${oci_identity_compartment.homelab.name}",
    "zero block-storage quotas in compartment ${oci_identity_compartment.homelab.name}",
    "set block-storage quota total-storage-gb to 200 in compartment ${oci_identity_compartment.homelab.name}",
    "set block-storage quota volume-count to 2 in compartment ${oci_identity_compartment.homelab.name}",
  ]
}

# OCI has no hard spending cap, so every quota family is zeroed tenancy-wide
# except free identity/networking and the VM's A1 + block storage allowance.
# The family list comes from the Limits API, so new services show up in plan.
data "oci_limits_services" "all" {
  compartment_id = var.tenancy_ocid
}

data "oci_limits_limit_definitions" "service" {
  for_each       = toset([for s in data.oci_limits_services.all.services : s.name])
  compartment_id = var.tenancy_ocid
  service_name   = each.key
}

locals {
  free_quota_families = [
    "cloud-shell", "compartments", "identity", "limits", "notifications",
    "organizations", "regions", "subscription-pricing", "vcn", "vcnip",
  ]
  zeroed_quota_families = sort([
    for name, d in data.oci_limits_limit_definitions.service : name
    if anytrue([for l in d.limit_definitions : l.are_quotas_supported]) && !contains(local.free_quota_families, name)
  ])
}

resource "oci_limits_quota" "tenancy_free_only" {
  compartment_id = var.tenancy_ocid
  name           = "tenancy-always-free-only"
  description    = "Refuse anything outside the Always Free allowance anywhere in the tenancy"
  statements = concat(
    [for f in local.zeroed_quota_families : "zero ${f} quotas in tenancy"],
    [
      "zero compute-core quotas in tenancy",
      "set compute-core quota standard-a1-core-count to 2 in tenancy",
      "set compute-core quota standard-a1-core-regional-count to 2 in tenancy",
      "zero compute-memory quotas in tenancy",
      "set compute-memory quota standard-a1-memory-count to 12 in tenancy",
      "set compute-memory quota standard-a1-memory-regional-count to 12 in tenancy",
      "set block-storage quota total-storage-gb to 200 in tenancy",
      "set block-storage quota volume-count to 2 in tenancy",
    ],
  )
}

resource "oci_budget_budget" "tenancy" {
  compartment_id = var.tenancy_ocid
  target_type    = "COMPARTMENT"
  targets        = [var.tenancy_ocid]
  amount         = 1
  reset_period   = "MONTHLY"
  display_name   = "homelab-any-spend"
  description    = "Any spend at all is a mistake on this tenancy"
}

resource "oci_budget_alert_rule" "any_spend" {
  budget_id      = oci_budget_budget.tenancy.id
  type           = "ACTUAL"
  threshold      = 1
  threshold_type = "PERCENTAGE"
  display_name   = "any-actual-spend"
  recipients     = var.budget_alert_email
  message        = "Oracle Cloud tenancy has actual spend. Everything here should be Always Free."
}

resource "oci_budget_alert_rule" "forecast" {
  budget_id      = oci_budget_budget.tenancy.id
  type           = "FORECAST"
  threshold      = 100
  threshold_type = "PERCENTAGE"
  display_name   = "forecast-over-budget"
  recipients     = var.budget_alert_email
  message        = "Oracle Cloud tenancy is forecast to spend money this month."
}

output "compartment_ocid" {
  value = oci_identity_compartment.homelab.id
}

output "terraform_user_ocid" {
  value = oci_identity_user.terraform.id
}

output "terraform_api_key_fingerprint" {
  value = oci_identity_api_key.terraform.fingerprint
}
