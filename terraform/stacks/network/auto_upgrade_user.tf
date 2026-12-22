# Used by router-auto-upgrade on the Proxmox host (ansible/roles/router_auto_upgrade).
# The terraform user cannot reboot; this one can, but only over REST from that host.
resource "routeros_system_user_group" "auto_upgrade" {
  name = "auto-upgrade"
  # RouterOS wants policy for package updates and ftp for writing the export file.
  policy  = ["read", "write", "reboot", "policy", "ftp", "api", "rest-api"]
  comment = "Managed by Terraform"
}

resource "routeros_system_user" "auto_upgrade" {
  name     = "auto-upgrade"
  group    = routeros_system_user_group.auto_upgrade.name
  address  = "10.0.10.10/32"
  password = var.router_auto_upgrade_password
  comment  = "Managed by Terraform"
}
