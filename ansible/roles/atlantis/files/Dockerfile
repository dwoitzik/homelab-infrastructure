ARG BASE_IMAGE=ghcr.io/runatlantis/atlantis:v0.50.0@sha256:83570c831dd301871704b02375a20914a2d14cdb3192ea66170877e4aad05832
FROM ${BASE_IMAGE}

# SEC-007: trust Proxmox's self-signed cluster CA so the bpg/proxmox Terraform
# provider can verify TLS (insecure = false) instead of skipping verification
# entirely. Public CA cert only, no secret material.
USER root
COPY pve-root-ca.crt /usr/local/share/ca-certificates/pve-root-ca.crt
RUN update-ca-certificates
USER atlantis
