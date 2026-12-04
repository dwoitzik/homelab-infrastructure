# Read-only identity for .github/workflows/oci-capacity-watch.yml. It can ask
# whether A1 capacity exists and nothing else, so its key can live in a
# GitHub-hosted runner's secrets.
resource "oci_identity_group" "capacity_watch" {
  compartment_id = var.tenancy_ocid
  name           = "capacity-watch"
  description    = "API-only identity that may only create compute capacity reports"
}

resource "oci_identity_user" "capacity_watch" {
  compartment_id = var.tenancy_ocid
  name           = "capacity-watch"
  description    = "API-only identity for the A1 capacity watch workflow"
  email          = "capacity-watch@example.com"
}

resource "oci_identity_user_capabilities_management" "capacity_watch" {
  user_id                      = oci_identity_user.capacity_watch.id
  can_use_api_keys             = true
  can_use_auth_tokens          = false
  can_use_console_password     = false
  can_use_customer_secret_keys = false
  can_use_smtp_credentials     = false
}

resource "oci_identity_user_group_membership" "capacity_watch" {
  group_id = oci_identity_group.capacity_watch.id
  user_id  = oci_identity_user.capacity_watch.id
}

# Private half is the OCI_CAPACITY_WATCH_KEY secret of the GitHub repository.
resource "oci_identity_api_key" "capacity_watch" {
  user_id   = oci_identity_user.capacity_watch.id
  key_value = file("${path.module}/capacity-watch.pub.pem")
}

resource "oci_identity_policy" "capacity_watch" {
  compartment_id = var.tenancy_ocid
  name           = "capacity-watch"
  description    = "Capacity reports for the homelab compartment, nothing else"
  statements = [
    "Allow group ${oci_identity_group.capacity_watch.name} to manage compute-capacity-reports in compartment ${oci_identity_compartment.homelab.name}",
  ]
}

output "capacity_watch_user_ocid" {
  value = oci_identity_user.capacity_watch.id
}

output "capacity_watch_api_key_fingerprint" {
  value = oci_identity_api_key.capacity_watch.fingerprint
}
