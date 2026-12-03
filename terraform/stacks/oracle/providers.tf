terraform {
  required_version = ">= 1.5.0"
  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "~> 9.15"
    }
  }
  backend "s3" {
    bucket = "terraform-state"
    key    = "oracle/terraform.tfstate"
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
}

# homelab-terraform user from ../oracle-bootstrap: manage rights inside the
# homelab compartment only. The key arrives base64-encoded because docker
# --env-file (terraform-apply.yml) cannot carry a multi-line PEM.
provider "oci" {
  tenancy_ocid = var.tenancy_ocid
  user_ocid    = var.user_ocid
  fingerprint  = var.fingerprint
  private_key  = base64decode(var.oci_private_key_b64)
  region       = var.region
}
