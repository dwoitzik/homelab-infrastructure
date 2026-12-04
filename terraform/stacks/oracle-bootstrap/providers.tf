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
    key    = "oracle-bootstrap/terraform.tfstate"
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

# Tenancy-admin identity from ~/.oci/config. This stack is the only one that
# needs it; see README.md for why it is not run by terraform-apply.yml.
provider "oci" {
  config_file_profile = var.oci_config_profile
  region              = var.region
}
