# oracle-bootstrap

Tenancy-level guard rails for Oracle Cloud (ADR-091): the `homelab` compartment, the
API-only `homelab-terraform` user and group, the policy that limits that group to the
compartment, the Always Free quotas (compartment and tenancy-wide) and the tenancy budget.

It needs a tenancy administrator's API key, which the self-hosted runner deliberately does
not hold, so it is not run by `terraform-apply.yml` (the workflows refuse it).

## Apply

1. In the OCI console, as the administrator: Profile, API keys, Add API key, paste a public
   key you generated locally. Put the resulting config preview in `~/.oci/config` as
   `[DEFAULT]`.
2. Export the state-backend credentials (`vault_atlantis_aws_access_key_id` /
   `_secret_access_key` from Ansible Vault as `AWS_ACCESS_KEY_ID` /
   `AWS_SECRET_ACCESS_KEY`, plus `AWS_REGION=homelab`) and
   `TF_VAR_budget_alert_email`.
3. `terraform init && terraform plan -out plan && terraform apply plan`
4. Delete the administrator API key in the console again.

## Rotating the homelab-terraform key

Generate a new key pair, replace `homelab-terraform.pub.pem`, apply, put the private key
in Ansible Vault as `vault_oci_terraform_private_key`, update `fingerprint` in
`../oracle/variables.tf`, and re-run the `atlantis` role so `terraform-runner.env` picks it
up.
