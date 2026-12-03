variable "oci_config_profile" {
  description = "Profile in ~/.oci/config holding a tenancy administrator API key."
  type        = string
  default     = "DEFAULT"
}

variable "tenancy_ocid" {
  description = "OCID of the Oracle Cloud tenancy (not a secret)."
  type        = string
  default     = "ocid1.tenancy.oc1..aaaaaaaazxioyfygngyrflxlswucl5zf37q75hat2c6qfjxv3cjnktnklyjq"
}

variable "region" {
  description = "Home region of the tenancy."
  type        = string
  default     = "eu-frankfurt-1"
}

variable "budget_alert_email" {
  description = "Recipient of the budget alert. Passed at apply time so it stays out of the repository."
  type        = string
  sensitive   = true
}
