# ADR-090: Thread border router and Matter server on rpi-srv-02

**Date:** 2026-12-02
**Status:** Accepted. Matter server applied 2026-12-03; Bluetooth enabled in `config.txt`,
active after the next reboot; the border router is deployed but gated off until the
radio is plugged in and flashed.
**Relates to:** ADR-029 and ADR-088 (rpi-srv-02 as standby host), ADR-030 (Authelia
Postgres standby), ADR-033 (public exposure allowlist)

## Context

Home Assistant runs in k3s (`kubernetes/apps/home-assistant`, namespace `apps`, pod
network, behind Traefik and Authelia). The first smart home devices are lights in the
bedroom/office: IKEA KAJPLATS bulbs (Matter over Thread) and a TP-Link Tapo L900-5 strip
(Wi-Fi). Phones, the TV and every Wi-Fi device sit on the ISP FritzBox LAN
(`192.168.178.0/24`); Home Assistant sits on VLAN 20 behind the MikroTik, which reaches the
FritzBox LAN through `ether1` with source NAT.

A Thread network needs a radio and an OpenThread Border Router (OTBR); Matter devices need
a Matter controller (the OHF Matter Server) that Home Assistant drives over a websocket.

## Decision

### 1. Thread, not Wi-Fi Matter

Matter over Wi-Fi depends on IPv6 link-local reachability and mDNS between controller and
device. With the devices on the FritzBox LAN and Home Assistant on VLAN 20 that would need
an mDNS reflector and IPv6 routing across the NAT boundary, both fragile and both outside
what the FritzBox can be told to do. A Thread mesh has its own radio and its own IPv6
prefix; the only IP path that matters is between the border router and the Matter server,
and both run on the same host. Wi-Fi devices are limited to ones with a local API that
works by IP across the router (Tapo through the `tplink` integration).

### 2. On rpi-srv-02, not in k3s

- **USB and placement.** The radio is a USB stick; the k3s nodes are VMs on
  `pve-mgmt-01`, so the stick would need USB passthrough into one VM, and the pod would
  have to be pinned to that VM with host networking. `rpi-srv-02` is bare metal, a metre
  from the FritzBox, with a free USB 2.0 port (the SSD uses USB 3, whose noise is a known
  2.4 GHz interferer; the stick goes on an extension cable).
- **Host networking.** OTBR creates `wpan0`, sends router advertisements on the
  backbone interface and runs mDNS. The Matter server must sit on the same host network
  to reach the Thread prefix. Both are a poor fit for the pod network and NetworkPolicy.
- **Independence from pve-mgmt-01.** Lights keep their mesh during a cluster outage;
  only Home Assistant's automations stop.

Costs, accepted: `rpi-srv-02` already carries the DNS secondary, the keepalived backup,
the Tailscale subnet route and the warm standbys (ADR-029/030/088). Both containers are
memory-capped, run in their own compose projects, and touch nothing those services use.
`rpi-srv-01` was not chosen because it holds the DNS master role and has no SSD for state.

### 3. Shape on the Pi (`ansible/roles/thread_matter`)

- **Matter server**: host network, websocket on 5580, state on `/mnt/ssd/thread-matter`.
  Runs all the time.
- **OTBR**: host network, radio at a udev-made `/dev/thread_rcp`, backbone `eth0`, REST
  API on 8091 (8081, its default, is taken by the standby health endpoint), web UI off.
  `otbr.service` is started by the stick's udev rule and only runs once a marker file
  says the stick has been flashed and verified, so nothing loops or alerts before the
  hardware exists or while it still runs Zigbee firmware.
- **Host firewall** (`inet hostfw`, `rpi_optimize`): 5580 and 8091 only from the three
  k3s nodes (pods are SNATed to the node address); mDNS only on `eth0`; everything from
  `wpan0` (the Thread mesh is our own devices, and Matter devices send reports
  unsolicited after conntrack has forgotten the subscription, the documented cause of
  sleepy devices dropping their subscriptions every 15 to 30 minutes).
- **IPv6 on the host**: `eth0` has link-local and the VLAN's ULA through NetworkManager,
  which handles router advertisements in user space (kernel `accept_ra` stays 0);
  forwarding is already 1 for Tailscale. OTBR's `setup-host` sets `accept_ra=2` and
  `accept_ra_rt_info_max_plen=64` so a host learns routes to *other* border routers'
  prefixes. With the Matter server on the border router itself the Thread prefixes are
  on `wpan0`, so this is left to NetworkManager rather than fought over in sysctl.
- **Thread channel 25**: the FritzBox 2.4 GHz radio is pinned to channel 6, which
  overlaps Thread channels 11 to 18; 25 is clear of Wi-Fi channels 1 to 11.
- **Firmware**: the RCP image and a pinned `universal-silabs-flasher` are staged on the
  Pi; `thread-rcp-flash` flashes, verifies and only then releases the OTBR.

### 4. Home Assistant side

Home Assistant keeps its pod network. A NetworkPolicy allows the pod to `10.0.20.3`
TCP 5580 and 8091. The Matter, Thread, OTBR, TP-Link and Google Cast integrations are UI
config entries, set up by the runbook rather than by editing `.storage`.

### 5. Commissioning over the Pi's Bluetooth

The usual path, the Home Assistant Companion app on Android, does not work here. Google
Play Services performs the BLE step and then has to discover the device by mDNS and reach
its Thread address over IPv6; both only work on the border router's segment, and the
phones are on the FritzBox LAN. (At the time `ha.woitzik.dev` also sat behind Authelia,
which the app's API calls cannot pass; ADR-092 removed that.) The browser UI cannot commission over the server's
Bluetooth either (it always sends `network_only`).

So the Matter server commissions over the Pi's onboard Bluetooth: BlueZ on the host, the
container talks to it over the system D-Bus (`NOBLE_BINDINGS=dbus`, `/run/dbus`
read-only, no extra capabilities). `rpi_optimize_disable_bluetooth: false` for this host
re-enables the adapter that `rpi_optimize` switches off on every Pi. `matter-commission`
on the Pi takes the pairing code from stdin and sends `commission_with_code`. The cost is
one radio switched back on and a reboot to apply it.

Options considered: a second NIC on the Pi in the FritzBox LAN as the OTBR backbone (the
"proper" Matter topology, but it puts a security-relevant host into the ISP LAN and
needs hardware); a temporary phone on VLAN 20 (no Wi-Fi there); commissioning into
Google Home through a Google TV border router and sharing (that mesh would sit on the
FritzBox LAN, out of the Matter server's reach).

## Consequences

- One more stateful service on `rpi-srv-02`: the Matter server's fabric credentials and
  node store live on its SSD. Losing them means re-commissioning every device. Covered by
  the Pi's existing backups of `/mnt/ssd` only if listed there; see the runbook.
- RCP firmware and OTBR versions must stay compatible (Spinel/RCP API). Renovate opens
  PRs for both images and the flasher, never auto-merged; an OTBR bump is applied only
  after checking the RCP firmware release notes.
- `avahi-daemon` on the Pi is masked: OpenThread and the Matter server bring their own
  mDNS, and a third responder on port 5353 is a known source of lost answers.
- The OTBR container writes `ip6tables`/`iptables` rules into the host namespace
  (forwarding between `wpan0` and `eth0`, and IPv4 `FORWARD -i/-o eth0 ACCEPT` for its
  NAT44). The Pi already forwards for the Tailscale subnet route; these rules are
  accepted as upstream ships them and are removed again when the container stops.
- The Matter server's state is one copy on the Pi's SSD until an off-host backup exists
  (ROADMAP).

## Options considered

- **Zigbee (ZHA) on the same stick.** Works across subnets just as well, but KAJPLATS and
  newer IKEA devices are Matter over Thread, and Thread devices are where IKEA and others
  are going.
- **A commercial Thread border router (Google TV Streamer, Nest Hub, Apple TV).** It
  would sit on the FritzBox LAN, the opposite side of the router from Home Assistant; the
  Matter server could not reach its Thread prefix without IPv6 routing and mDNS across the
  NAT boundary.
- **SkyConnect/ZBT-2.** Same architecture; sold out or overpriced at the time of purchase.
