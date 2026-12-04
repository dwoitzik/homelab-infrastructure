resource "oci_core_vcn" "homelab" {
  compartment_id = var.compartment_ocid
  cidr_blocks    = ["10.200.0.0/24"]
  display_name   = "homelab"
  dns_label      = "homelab"
}

resource "oci_core_internet_gateway" "homelab" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.homelab.id
  display_name   = "homelab"
  enabled        = true
}

resource "oci_core_route_table" "public" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.homelab.id
  display_name   = "public"

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.homelab.id
  }
}

# Only the Tailscale WireGuard port is open from the internet. SSH and every
# service on the VM are reached over the tailnet; there is no public port 22.
resource "oci_core_security_list" "public" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.homelab.id
  display_name   = "public"

  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
    stateless   = false
  }

  ingress_security_rules {
    source    = "0.0.0.0/0"
    protocol  = "17"
    stateless = false
    udp_options {
      min = 41641
      max = 41641
    }
  }

  # Path MTU discovery.
  ingress_security_rules {
    source    = "0.0.0.0/0"
    protocol  = "1"
    stateless = false
    icmp_options {
      type = 3
      code = 4
    }
  }
}

resource "oci_core_subnet" "public" {
  compartment_id             = var.compartment_ocid
  vcn_id                     = oci_core_vcn.homelab.id
  cidr_block                 = "10.200.0.0/24"
  display_name               = "public"
  dns_label                  = "public"
  route_table_id             = oci_core_route_table.public.id
  security_list_ids          = [oci_core_security_list.public.id]
  prohibit_public_ip_on_vnic = false
}
