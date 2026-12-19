# Terraform toolbox for the self-hosted plan, apply and drift workflows. The tag is
# the Terraform version; scripts/check-terraform-version.sh keeps CI's pin equal to it.
FROM hashicorp/terraform:1.17.3@sha256:6d6999dfef9c3b8c2e2b34bd13cd8c5f856b17565933d505c62add4893891a0f

# SEC-007: trust Proxmox's self-signed cluster CA so the bpg/proxmox provider can
# verify TLS (insecure = false). Public CA cert only, no secret material.
COPY pve-root-ca.crt /usr/local/share/ca-certificates/pve-root-ca.crt
RUN update-ca-certificates
USER 65534:65534
