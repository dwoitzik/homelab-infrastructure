###############################################################################
# Inbound Port Forwards (WAN -> internal services)
# Last applied: 2026-07-01 (MC port forwards removed, playit.gg replaces WAN exposure)
#
# Minecraft (25565) and Cobblemon (25566) port forwards removed 2026-07-01:
# - Main Minecraft (25565): now routed via playit.gg tunnel (mc.woitzik.dev
#   CNAME in cloudflare stack). FritzBox WAN ports closed.
# - Cobblemon (25566): internal-only going forward, no external access.
# Matching forward-chain rules (fwd_wan_minecraft, fwd_wan_cobblemon) also
# removed from firewall_extra.tf.
# removed blocks tell Terraform to destroy these resources that no longer exist
# in config. Workaround for TF "Resource has no configuration" bug (#34992)
# that fires when removing routeros resources without explicit removed blocks.
removed {
  from = routeros_ip_firewall_nat.dstnat_minecraft
  lifecycle { destroy = true }
}
removed {
  from = routeros_ip_firewall_nat.dstnat_cobblemon
  lifecycle { destroy = true }
}

###############################################################################
# headscale.woitzik.dev direct WAN exposure (2026-08-28)
#
# Cloudflare Tunnel doesn't support headscale's TS2021 protocol upgrade at
# all (confirmed: neither Traefik nor cloudflared forward a non-"websocket"
# Upgrade header value, and headscale's own docs say Cloudflare Tunnel/Proxy
# "is not supported and will not work"). Routed via the DMZ reverse proxy
# instead -- FritzBox forwards its WAN port to this router's ether1 IP,
# which forwards here to ct-dmz-proxy-01 (nginx + CrowdSec), which proxies
# to headscale's dedicated LoadBalancer IP (10.0.20.201), bypassing Traefik
# for the same reason. FritzBox's own forward is out of Terraform's reach
# (ISP router, not IaC-managed) -- configured manually.
# dst_address pinned to ether1's IP: only the FritzBox forward target matches
# (else every TCP/443 on ether1 hit the DMZ proxy, hijacking LAN HTTPS).
###############################################################################

resource "routeros_ip_firewall_nat" "dstnat_headscale_dmz" {
  chain        = "dstnat"
  action       = "dst-nat"
  in_interface = "ether1"
  dst_address  = "192.168.178.10"
  protocol     = "tcp"
  dst_port     = "443"
  to_addresses = "10.0.30.2"
  to_ports     = "443"
  comment      = "headscale.woitzik.dev -> DMZ reverse proxy (nginx+CrowdSec), see nat_portforward.tf header"
}

# Flood guard for the WAN-exposed TCP port (>32 concurrent per source: 1h drop).
# FritzBox-LAN hairpin traffic is exempt, it can share one source. ADR-086.
resource "routeros_ip_firewall_filter" "fwd_wan_headscale_flood_drop" {
  chain            = "forward"
  action           = "drop"
  in_interface     = "ether1"
  dst_address      = "10.0.30.2"
  dst_port         = "443"
  protocol         = "tcp"
  src_address_list = "wan_conn_flood"
  place_before     = routeros_ip_firewall_filter.fwd_wan_headscale_dmz.id
  comment          = "WAN -> DMZ 443: drop sources on wan_conn_flood, ADR-086"

  lifecycle {
    ignore_changes = [place_before]
  }
}

resource "routeros_ip_firewall_filter" "fwd_wan_headscale_flood_detect" {
  chain                = "forward"
  action               = "add-src-to-address-list"
  in_interface         = "ether1"
  dst_address          = "10.0.30.2"
  dst_port             = "443"
  protocol             = "tcp"
  connection_state     = "new"
  src_address          = "!192.168.178.0/24"
  connection_limit     = "32,32"
  address_list         = "wan_conn_flood"
  address_list_timeout = "1h"
  place_before         = routeros_ip_firewall_filter.fwd_wan_headscale_flood_drop.id
  comment              = "WAN -> DMZ 443: >32 concurrent connections per source, ADR-086"

  lifecycle {
    ignore_changes = [place_before]
  }
}

resource "routeros_ip_firewall_filter" "fwd_wan_headscale_dmz" {
  chain        = "forward"
  action       = "accept"
  dst_address  = "10.0.30.2"
  dst_port     = "443"
  protocol     = "tcp"
  place_before = routeros_ip_firewall_filter.fwd_09b_dmz_to_headscale.id
  comment      = "WAN -> DMZ headscale proxy, matches dstnat_headscale_dmz"

  lifecycle {
    ignore_changes = [place_before]
  }
}

# headscale standby failover (ADR-088): while headscale-standby on rpi-srv-02 answers,
# netwatch lists the WAN address and new WAN 443 connections go to its front end.
# Lives on the router because Terraform cannot run in the pve-mgmt-01 outage.
# http-get counts 1xx-2xx as up (RouterOS default; 7.24.1 has no http-code-min/max).
resource "routeros_tool_netwatch" "ha_headscale_standby" {
  name        = "ha_headscale_standby"
  type        = "http-get"
  host        = "10.0.20.3"
  port        = 8081
  src_address = "10.0.20.1"
  interval    = "10s"
  timeout     = "3s"
  up_script   = ":if ([:len [/ip firewall address-list find list=ha_headscale_standby]] = 0) do={ /ip firewall address-list add list=ha_headscale_standby address=192.168.178.10 comment=\"netwatch ha_headscale_standby, ADR-088\" }"
  down_script = "/ip firewall address-list remove [find list=ha_headscale_standby]"
  comment     = "headscale standby on rpi-srv-02 answers: public headscale goes there, ADR-088"
}

resource "routeros_ip_firewall_nat" "dstnat_headscale_standby" {
  chain            = "dstnat"
  action           = "dst-nat"
  in_interface     = "ether1"
  dst_address      = "192.168.178.10"
  dst_address_list = "ha_headscale_standby"
  protocol         = "tcp"
  dst_port         = "443"
  to_addresses     = "10.0.20.3"
  to_ports         = "8443"
  place_before     = routeros_ip_firewall_nat.dstnat_headscale_dmz.id
  comment          = "headscale.woitzik.dev -> rpi-srv-02 standby front end while netwatch ha_headscale_standby is up, ADR-088"

  lifecycle {
    ignore_changes = [place_before]
  }
}

resource "routeros_ip_firewall_filter" "fwd_wan_headscale_standby_flood_drop" {
  chain            = "forward"
  action           = "drop"
  in_interface     = "ether1"
  dst_address      = "10.0.20.3"
  dst_port         = "8443"
  protocol         = "tcp"
  src_address_list = "wan_conn_flood"
  place_before     = routeros_ip_firewall_filter.fwd_wan_headscale_standby.id
  comment          = "WAN -> standby 8443: drop sources on wan_conn_flood, ADR-086/088"

  lifecycle {
    ignore_changes = [place_before]
  }
}

resource "routeros_ip_firewall_filter" "fwd_wan_headscale_standby_flood_detect" {
  chain                = "forward"
  action               = "add-src-to-address-list"
  in_interface         = "ether1"
  dst_address          = "10.0.20.3"
  dst_port             = "8443"
  protocol             = "tcp"
  connection_state     = "new"
  src_address          = "!192.168.178.0/24"
  connection_limit     = "32,32"
  address_list         = "wan_conn_flood"
  address_list_timeout = "1h"
  place_before         = routeros_ip_firewall_filter.fwd_wan_headscale_standby_flood_drop.id
  comment              = "WAN -> standby 8443: >32 concurrent connections per source, ADR-086/088"

  lifecycle {
    ignore_changes = [place_before]
  }
}

resource "routeros_ip_firewall_filter" "fwd_wan_headscale_standby" {
  chain                = "forward"
  action               = "accept"
  in_interface         = "ether1"
  connection_nat_state = "dstnat"
  dst_address          = "10.0.20.3"
  dst_port             = "8443"
  protocol             = "tcp"
  place_before         = routeros_ip_firewall_filter.fwd_99_drop_all.id
  comment              = "WAN -> headscale standby front end, matches dstnat_headscale_standby, ADR-088"

  lifecycle {
    ignore_changes = [place_before]
  }
}

# Tailscale WireGuard: lets peers behind a hard (mobile carrier) NAT reach
# rpi-srv-02's host tailscaled directly instead of via DERP (ADR-076). Needs the
# manual FritzBox forward UDP 41641 -> 192.168.178.10.

resource "routeros_ip_firewall_nat" "dstnat_tailscale_wireguard" {
  chain        = "dstnat"
  action       = "dst-nat"
  in_interface = "ether1"
  dst_address  = "192.168.178.10"
  protocol     = "udp"
  dst_port     = "41641"
  to_addresses = "10.0.20.3"
  to_ports     = "41641"
  comment      = "Tailscale WireGuard -> rpi-srv-02 host tailscaled, ADR-076"
}

resource "routeros_ip_firewall_filter" "fwd_wan_tailscale_wireguard" {
  chain        = "forward"
  action       = "accept"
  in_interface = "ether1"
  dst_address  = "10.0.20.3"
  dst_port     = "41641"
  protocol     = "udp"
  place_before = routeros_ip_firewall_filter.fwd_99_drop_all.id
  comment      = "WAN -> Tailscale WireGuard on rpi-srv-02, matches dstnat_tailscale_wireguard"

  lifecycle {
    ignore_changes = [place_before]
  }
}

###############################################################################
# Outbound NAT (GIT-009) — these two srcnat rules existed live but were never
# declared in Terraform at all; basic internet access for the whole homelab
# depended on undocumented, unmanaged router config.
###############################################################################

# Outbound internet masquerade for everything behind ether1 (WAN).
#
# Live rule (*5) actually stores this match as out-interface-list pointing at
# interface-list id *2000010 — but that list no longer exists (confirmed via
# GET /rest/interface/list against the live router: only the 4 RouterOS
# builtin lists remain). The rule still passes real traffic (1262 pkts /
# ~190KB at time of writing) because RouterOS keeps matching on the cached
# internal reference even though the management API can no longer resolve it
# to a name. Declaring this as a plain out_interface = "ether1" match instead
# of trying to recreate the dangling list — ether1 is the WAN interface
# everywhere else in this codebase, and this is the simpler, supportable
# config going forward.
resource "routeros_ip_firewall_nat" "srcnat_masquerade_wan" {
  chain         = "srcnat"
  action        = "masquerade"
  out_interface = "ether1"
  ipsec_policy  = "out,none"
  comment       = "NAT: Outbound Internet Access"
}

# Masquerade MGMT (VLAN 10) -> SRV (VLAN 20) so return traffic routes back
# correctly — e.g. PBS/Proxmox on VLAN 10 reaching services on VLAN 20.
resource "routeros_ip_firewall_nat" "srcnat_masquerade_mgmt_to_srv" {
  chain       = "srcnat"
  action      = "masquerade"
  src_address = "10.0.10.0/24"
  dst_address = "10.0.20.0/24"
  comment     = "NAT: Masquerade MGMT to SRV for return traffic"
}

# Same problem as MGMT->SRV above, for VLAN 100.
resource "routeros_ip_firewall_nat" "srcnat_masquerade_admin_to_srv" {
  chain       = "srcnat"
  action      = "masquerade"
  src_address = "10.0.100.0/24"
  dst_address = "10.0.20.0/24"
  comment     = "NAT: Masquerade Admin to SRV for return traffic"
}

# Same return-traffic problem as Admin->SRV above, for the FritzBox LAN:
# Wi-Fi clients reach SRV via FritzBox static route 10.0.0.0/8->192.168.178.10,
# so SRV return traffic must be masqueraded back through ether1.
resource "routeros_ip_firewall_nat" "srcnat_masquerade_heimnetz_to_srv" {
  chain       = "srcnat"
  action      = "masquerade"
  src_address = "192.168.178.0/24"
  dst_address = "10.0.20.0/24"
  comment     = "NAT: Masquerade Heimnetz to SRV for return traffic"
}

# FritzBox-LAN Minecraft players land on the DMZ stream proxy; same
# return-traffic masquerade rationale as the SRV rule above (ADR-055).
resource "routeros_ip_firewall_nat" "srcnat_masquerade_heimnetz_to_dmz" {
  chain       = "srcnat"
  action      = "masquerade"
  src_address = "192.168.178.0/24"
  dst_address = "10.0.30.0/24"
  comment     = "NAT: Masquerade Heimnetz to DMZ (Minecraft) for return traffic"
}
