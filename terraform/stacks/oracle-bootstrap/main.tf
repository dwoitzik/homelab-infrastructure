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
