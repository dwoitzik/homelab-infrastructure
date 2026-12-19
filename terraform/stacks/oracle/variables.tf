variable "tenancy_ocid" {
  description = "OCID of the Oracle Cloud tenancy."
  type        = string
  default     = "ocid1.tenancy.oc1..aaaaaaaazxioyfygngyrflxlswucl5zf37q75hat2c6qfjxv3cjnktnklyjq"
}

variable "compartment_ocid" {
  description = "homelab compartment created by ../oracle-bootstrap."
  type        = string
  default     = "ocid1.compartment.oc1..aaaaaaaadxbbeduojbnpr6jba7pzsb2jnax6hcbmb4uaffplpdhizudc7gmq"
}

variable "user_ocid" {
  description = "homelab-terraform API user created by ../oracle-bootstrap."
  type        = string
  default     = "ocid1.user.oc1..aaaaaaaa5jewoey2nyuwctquqpdcwdfm5vku5huoilpyfllukzvoirmbtmwq"
}

variable "fingerprint" {
  description = "Fingerprint of the homelab-terraform API key."
  type        = string
  default     = "f5:ef:a6:be:c3:fb:39:7c:de:52:17:d2:a1:c3:dc:1f"
}

variable "oci_private_key_b64" {
  description = "Base64 of the homelab-terraform API private key (Ansible Vault vault_oci_terraform_private_key)."
  type        = string
  sensitive   = true
}

variable "region" {
  description = "OCI region."
  type        = string
  default     = "eu-frankfurt-1"
}

variable "availability_domain_index" {
  description = "Which AD to place the VM in. oci-capacity-claim rotates it between attempts while the VM does not exist yet."
  type        = number
  default     = 0
}

variable "tailscale_authkey" {
  description = "Single-use, tag:cloud Headscale pre-auth key, consumed by cloud-init on first boot only (Ansible Vault vault_oci_tailscale_authkey)."
  type        = string
  sensitive   = true
}

variable "ssh_public_keys" {
  description = "Keys for the ubuntu user: the admin key and the Proxmox host's drift-check key, which oci-capacity-claim uses to run the first Ansible play. SSH is reachable over the tailnet only."
  type        = list(string)
  default = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJqyhlsY7Ji2Hv3tK1dz0TtAxgVP5quj8UP3JpJnnxL9",
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM9xd4XyETrx+nxcrG9LxPIV/hunRXRHOpFGb24g2TjJ",
  ]
}
