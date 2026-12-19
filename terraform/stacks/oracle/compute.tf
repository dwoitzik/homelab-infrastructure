data "oci_identity_availability_domains" "ads" {
  compartment_id = var.tenancy_ocid
}

data "oci_core_images" "ubuntu_arm" {
  compartment_id           = var.compartment_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = "VM.Standard.A1.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

locals {
  availability_domain = data.oci_identity_availability_domains.ads.availability_domains[var.availability_domain_index].name
}

# Always Free sizing; the compartment quota in ../oracle-bootstrap refuses
# anything larger, so a typo here fails at apply instead of billing.
resource "oci_core_instance" "oci_fra_01" {
  compartment_id      = var.compartment_ocid
  availability_domain = local.availability_domain
  display_name        = "oci-fra-01"
  shape               = "VM.Standard.A1.Flex"

  shape_config {
    ocpus         = 2
    memory_in_gbs = 12
  }

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ubuntu_arm.images[0].id
    boot_volume_size_in_gbs = 50
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.public.id
    assign_public_ip = true
    hostname_label   = "oci-fra-01"
  }

  instance_options {
    are_legacy_imds_endpoints_disabled = true
  }

  launch_options {
    network_type                        = "PARAVIRTUALIZED"
    is_pv_encryption_in_transit_enabled = true
  }

  metadata = {
    ssh_authorized_keys = join("\n", var.ssh_public_keys)
    user_data = base64encode(templatefile("${path.module}/cloud-init.yaml.tftpl", {
      tailscale_authkey = var.tailscale_authkey
    }))
  }

  # cloud-init runs once and the auth key is single-use: a new image or a
  # rotated key must not rebuild the VM. Rebuild deliberately with -replace.
  lifecycle {
    ignore_changes = [metadata, source_details[0].source_id]
  }
}

# Restic repository for the offsite photo copy; OCI only stores ciphertext.
resource "oci_core_volume" "data" {
  # A launch that fails for capacity must leave no volume in an AD the next try may skip.
  depends_on = [oci_core_instance.oci_fra_01]

  compartment_id      = var.compartment_ocid
  availability_domain = local.availability_domain
  display_name        = "oci-fra-01-data"
  size_in_gbs         = 150
}

resource "oci_core_volume_attachment" "data" {
  attachment_type                     = "paravirtualized"
  instance_id                         = oci_core_instance.oci_fra_01.id
  volume_id                           = oci_core_volume.data.id
  device                              = "/dev/oracleoci/oraclevdb"
  is_pv_encryption_in_transit_enabled = true
}

output "public_ip" {
  value = oci_core_instance.oci_fra_01.public_ip
}

output "image" {
  value = data.oci_core_images.ubuntu_arm.images[0].display_name
}
