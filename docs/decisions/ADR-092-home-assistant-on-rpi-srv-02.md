# ADR-092: Home Assistant on rpi-srv-02

**Date:** 2026-12-05
**Status:** Accepted and applied the same day.
**Relates to:** ADR-090 (Thread border router and Matter server on rpi-srv-02), ADR-088
(rpi-srv-02 as standby host), ADR-033 (public exposure allowlist)

## Context

Home Assistant ran in k3s (`kubernetes/apps/home-assistant`, namespace `apps`) on a
`local-path` PVC, so the pod was pinned to `vm-srv-k3s-11`. All three k3s VMs run on the
single Proxmox host `pve-mgmt-01`. Since ADR-090 the Thread radio, the border router and
the Matter server run on `rpi-srv-02`.

The lights therefore depended on two machines: the Pi for the radio and the Proxmox host
for the automations. Every Proxmox reboot (kernel and ZFS updates, the k3s auto-upgrade,
the pending boot NVMe replacement) stopped every automation. On 2026-12-04 the TV was
switched off during a planned host reboot; the "TV off" automation never ran and the lamp
stayed in movie mode until it was reset by hand.

`rpi-srv-02` (Pi 4B, 8 GB) had 7 GB of memory free and a load of about 0.1 with the
Matter server, OTBR, AdGuard standby, Unbound and the headscale standby proxy on it. Home
Assistant's config directory is about 5 MB.

## Decision

Home Assistant runs on `rpi-srv-02` as a Docker container (`ansible/roles/home_assistant`),
host network, config on the SSD at `/mnt/ssd/home-assistant/config`.

- **Access goes through Traefik.** `ha.woitzik.dev` goes through Traefik with CrowdSec.
  The `home-assistant` Service in `apps` lost its selector and points at `10.0.20.3:8123`
  through a static EndpointSlice. The Pi's host firewall admits 8123 only from the k3s
  nodes, so Traefik and its CrowdSec bouncer cannot be bypassed from the LAN. Authelia was
  dropped from this route afterwards, see "Amendment: Companion app access" below.
- **Network paths.** Matter (`ws://10.0.20.3:5580`) and the OTBR REST API become local to
  the host. The FritzBox LAN devices (Tapo strip, TV, the FritzBox's TR-064 for presence)
  are reached through the existing `fwd_10_srv_to_wan` rule, which already covers the whole
  server VLAN; no router change.
- **`configuration.yaml` is in Git now**, rendered by the role (`trusted_proxies` are the
  three k3s node addresses, since pod traffic leaving the cluster is SNATed to the node).
  Automations, scripts, helpers and dashboards stay UI-managed in the config directory.
- **Backups keep their offsite copy.** HA's own nightly backup writes to
  `<config>/backups`. A timer on the Pi copies that directory to the `nfs-client` PVC
  `apps/home-assistant-backup`; a `pause` pod mounts the PVC so Velero's file-system
  backup takes it in `daily-backup` and in `daily-offsite` (R2). `HomeAssistantBackupStale`
  watches the newest backup HA wrote, `HomeAssistantBackupCopyStale` the last copy.
- **Monitoring.** The `thread-matter` blackbox job probes `/manifest.json`;
  `HomeAssistantDown` pages after 30 minutes. Docker's healthcheck plus the existing
  autoheal container restart a hung instance.
- **Presence from the Wi-Fi, not the FritzBox host table.** Most Wi-Fi clients roam on
  the devolo Magic 2 WiFi next adapters, and the FritzBox host table marks those as inactive
  even while they are connected; the phone counted as away the whole evening it was home.
  HA's own devolo integration cannot reach the adapters from this host: the OTBR, the
  Matter server and HA each hold UDP 5353, so the adapters' unicast mDNS answers land on
  the wrong socket. `wlan-presence.service` (in the role) asks both adapters for their
  associated stations over its own unicast mDNS socket per adapter, asks the FritzBox Wi-Fi
  over TR-064, and feeds `device_tracker.handy_wlan` through `device_tracker.see`. It only
  reports away after three minutes without the phone and never while a source is stale;
  `WlanPresenceStale` covers the service itself. The phone's MAC addresses live in Ansible
  Vault.
- **Rollback.** The k3s Deployment stayed at `replicas: 0` with its PVC for the first days.
  It was removed on 2026-12-08 after the Pi had run cleanly with daily backups reaching
  Velero; a rollback to k3s is now a fresh Deployment restored from an HA backup tar (see
  the app README), and a tar of the last k3s config is kept on the NFS server.

## Alternatives considered

- **Keep HA in k3s.** Every Proxmox maintenance window takes the lights down, and the boot
  NVMe is at the end of its rated life, so more of those windows are coming.
- **Home Assistant OS on separate hardware.** Better supervisor features (add-ons, backup
  agents), but a new device to buy and power, and it would not reuse the Pi's radio.
- **Restic from the Pi straight to R2.** The only R2 bucket is Velero's, which has no
  prefix; a foreign top-level directory there makes Velero mark the location invalid. A
  new bucket and token would need Cloudflare permissions the Terraform token does not
  have. Riding on Velero's existing offsite path needs neither.

## Consequences

- The Pi is now a single point of failure for the smart home, as it already was for the
  radio. It does not depend on Proxmox anymore. If the Pi dies, the restore is: install the
  role on any Debian arm64/amd64 host, copy the newest backup tar from the
  `home-assistant-backup` PVC (or from Velero), restore it in HA's onboarding screen.
- The SSD on `rpi-srv-02` also holds the Immich mirror (75 GB, 86% full). HA adds a few
  MB plus up to seven local backups.
- HA's backup schedule lives in HA's own storage, not in Git. `HomeAssistantBackupStale`
  catches it if someone turns it off.

## Amendment: Companion app access

The Home Assistant Companion app (Android widgets, quick tiles, phone sensors) talks to
the HA API directly and cannot complete an Authelia redirect, so with Authelia in front
the only client was the browser. The `ha-final` IngressRoute now carries only the
CrowdSec bouncer, and HA's own login gates access, the same model as Jellyfin and Immich
(ADR-064, ADR-033).

- **Exposure is unchanged.** `ha.woitzik.dev` has no public DNS record and is not in the
  Cloudflare Tunnel allowlist (ADR-033); it resolves only through the internal DNS and is
  reachable from the LAN and the tailnet.
- **Second factor moves into HA.** The single non-system user enables HA's TOTP module
  (profile, Multi-factor authentication modules). The app does this login once and then
  holds a refresh token, so there is no daily prompt.
- **Client address.** HA's login flow is bound to the client address and aborts with
  "IP address changed" if a later step arrives from another one. With Traefik's
  Service at `externalTrafficPolicy: Cluster`, kube-proxy SNATed every request to the
  address of whichever node forwarded it, which differed per Traefik replica, so the
  Companion app login failed at random. The Service now uses `Local`, so the address
  Traefik passes in `X-Forwarded-For` (trusted by HA from the k3s nodes) is stable: the
  client itself on VLAN 20, the router (`10.0.20.1`) for clients from other VLANs and the
  FritzBox LAN, which the MikroTik masquerades, and the subnet router for tailnet clients.
- **`ip_ban` stays off.** Most clients share the router's or the subnet router's
  address, so a ban after failed logins would lock out every LAN or VPN client at once.
  CrowdSec at Traefik is the brute-force control.
- **Rollback:** add `{name: authelia}` back to the route's middlewares.
