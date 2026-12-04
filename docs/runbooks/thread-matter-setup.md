# Runbook: Thread border router, Matter and the first devices

First-time setup of Matter over Thread for Home Assistant, in order, plus the TP-Link
Tapo strip and Google Cast. Architecture and reasons: ADR-090. Role details:
`ansible/roles/thread_matter/README.md`.

Commands marked **Pi** run on `rpi-srv-02` (`ssh dw@10.0.20.3`, then `sudo -i`).

## State before the hardware arrives

- Matter server running on `rpi-srv-02`, websocket `ws://10.0.20.3:5580/ws`, reachable
  only from the k3s nodes; blackbox job `thread-matter`, alert `MatterServerDown`.
- OTBR image pulled, `otbr.service` installed and inactive, udev rule in place.
- RCP firmware staged (`/opt/thread-matter/firmware/`, sha256 checked) and the flasher
  image built locally, so the flash needs no internet.
- Home Assistant: NetworkPolicies allow the pod to `10.0.20.3` TCP 5580/8091 and to the
  FritzBox LAN for Tapo (80, 4433, UDP 20002) and Cast (8008, 8009, 8443). The router
  already forwards VLAN 20 to `192.168.178.0/24` (rule `10: SRV - Internet access`, source
  NAT to `192.168.178.10`).
- Bluetooth: `dtoverlay=disable-bt` is removed from `config.txt`
  (`rpi_optimize_disable_bluetooth: false`). The adapter appears only after the next
  reboot of `rpi-srv-02`; until then the Matter server runs without BLE and
  `matter-commission` refuses to start. Step 0 below does the reboot.
- Raspberry Pi OS also soft-blocks the radio with rfkill, which keeps `hci0` DOWN; the
  role lifts the block (`rfkill list bluetooth` must show `Soft blocked: no`).

## Why commissioning goes through the Pi's Bluetooth, not the phone

The Home Assistant Companion app hands the BLE part to Google Play Services, which then
has to find the device by mDNS and reach its Thread address over IPv6. Both only work on
the border router's own network segment. The phones are on the FritzBox LAN and the
border router is on VLAN 20, so that path fails. In addition `ha.woitzik.dev` sits behind
Authelia two-factor, which the app's API calls cannot pass. The Matter server on the Pi
does the BLE step itself instead (`matter-commission`), which needs nothing from the
phone but the pairing code.

## 0. Reboot rpi-srv-02 for Bluetooth (planned, before step 6)

A planned reboot of the DNS secondary: the VIP stays on `rpi-srv-01`, the tailnet route
is served by the in-cluster router, the standbys reconnect by themselves.

```bash
dig +short @10.0.20.5 example.com          # VIP answers from rpi-srv-01 first
ssh dw@10.0.20.3 sudo systemctl reboot
# after it is back (about 90 s):
ls /sys/class/bluetooth/                     # hci0
cd ansible && ansible-playbook site.yml --limit rpi-srv-02 --tags thread_matter --check --diff
ansible-playbook site.yml --limit rpi-srv-02 --tags thread_matter   # adds BLE to the Matter server
docker exec -i matter-server node /tools/matter-command.mjs </dev/null | grep bluetooth_enabled   # true
```

Then the checks at the end of this runbook (DNS, keepalived, tailscaled, standbys).

## 1. Plug in the stick (owner)

1. Connect the SONOFF Dongle Plus MG24 to a **USB 2.0 (black)** port of `rpi-srv-02`
   through the USB extension cable. Keep the stick away from the SSD's USB 3 cable and
   from the Pi itself, antenna pointing up. Antenna screwed on.
2. **Pi**: the stick is recognised:

   ```bash
   ls -l /dev/thread_rcp /dev/serial/by-id/
   # /dev/thread_rcp -> ttyUSB0, by-id: usb-SONOFF_SONOFF_Dongle_Plus_MG24_<serial>-if00-port0
   systemctl status otbr.service   # "condition failed": not flashed yet, as intended
   ```

   No `/dev/thread_rcp`: check `udevadm info /dev/ttyUSB0 | grep -E 'ID_VENDOR_ID|ID_MODEL_ID'`
   against `thread_matter_rcp_usb_vendor/product` (10c4/ea60).

## 2. Flash the OpenThread RCP firmware

**Pi**:

```bash
thread-rcp-flash probe     # before: "EZSP" (Zigbee) at 115200
thread-rcp-flash           # flashes, probes again, writes the marker, starts otbr.service
```

Expected after the flash: the probe reports a `SPINEL` application at 460800 baud. If the
bootloader is not reached (`rts_dtr` reset failed), unplug the stick, open its case, hold
the BOOT button on the board while plugging it back in, and run `thread-rcp-flash` again
(button entry is from community reports, not SONOFF's documentation).

Baud rate of the staged firmware: **460800**, no hardware flow control (the firmware uses
XON/XOFF). Fallback if the radio is unstable (repeated `radio tx timeout` or `RCP failure`
in the log): SONOFF's own 2.4.4 build at 115200; change `thread_matter_rcp_firmware_*`
and `thread_matter_rcp_baudrate` together, run the role, flash again.

## 3. Start the border router

`thread-rcp-flash` already started it. **Pi**:

```bash
journalctl -u otbr.service -n 50 --no-pager   # no "RCP failure", no restart loop
docker exec otbr ot-ctl rcp version            # SL-OPENTHREAD/2.7.2.0_GitHub-fb0446f53
ip -br link show wpan0
```

## 4. Form the Thread network on channel 25

**Pi**:

```bash
thread-network-form
# Thread state: leader, channel: 25, network: home-thread, ext PAN ID: ...
# Thread dataset stored in the Matter server.
docker exec otbr ot-ctl mdns state             # Enabled
```

The script forms a network only if the OTBR has none, then hands the dataset to the
Matter server over its local websocket. It never prints the network key.

The blackbox job `thread-matter` probes the OTBR REST API
(`http://10.0.20.3:8091/node/state`); alert `ThreadBorderRouterDown`.

## 5. Home Assistant integrations

Each integration below is a config entry: Settings > Devices & services > Add
integration, or the same config flow over the REST API with the long-lived token in
Ansible Vault (`vault_home_assistant_token`). Do not edit `.storage` files.

| Integration               | Input                                                                          | Result                                         |
| ------------------------- | ------------------------------------------------------------------------------ | ---------------------------------------------- |
| Matter                    | uncheck "Use the official Matter Server app", URL `ws://10.0.20.3:5580/ws`     | Matter entry, no devices yet                   |
| Open Thread Border Router | URL `http://10.0.20.3:8091`                                                    | OTBR entry; Thread integration appears with it |
| Thread                    | Settings > Thread: the network `home-thread`, click **Make preferred network** |                                                |

Check: Settings > Thread shows `home-thread` on channel 25 with one border router.
The OTBR config flow would create a network on channel 15 if the OTBR had none; step 4
must come first.

## 6. Commission the KAJPLATS bulb (owner: bulb and code; Pi: command)

1. Owner: screw the bulb into a lamp within a few metres of `rpi-srv-02`, switch it on.
   A new bulb is in pairing mode for 15 minutes. A bulb that was paired before: switch it
   off and on six times in a row (about one second each) until it blinks, which resets it.
2. Owner: read the 11-digit pairing code from the bulb or its box (also on the leaflet;
   photograph it, the label is small).
3. **Pi**:

   ```bash
   matter-commission    # asks for the code, BLE + Thread, up to three minutes
   ```

4. The bulb appears in Home Assistant under Settings > Devices > Matter. Rename it and
   assign the area. If it fails: `docker logs --since 10m matter-server`, power-cycle the
   bulb, retry.

## 7. Tapo L900-5 (owner: app; HA: by IP)

1. Owner, Tapo app: add the strip on the FritzBox 2.4 GHz Wi-Fi as usual, update its
   firmware, then Me > Tapo Lab > **Third-Party Compatibility** on.
2. Owner, FritzBox (`http://192.168.178.1`): Heimnetz > Netzwerk > the strip >
   edit > **Diesem Netzwerkgerät immer die gleiche IPv4-Adresse zuweisen**. Note the IP.
3. Home Assistant: Add integration > **TP-Link Smart Home**, host = that IP, then the
   TP-Link cloud e-mail (case-sensitive) and password; the owner types these himself.
   Discovery does not cross the router, so the host is entered by IP.
4. Afterwards narrow `allow-egress-home-assistant-fritzbox-lan` from `192.168.178.0/24`
   to the reserved addresses (`kubernetes/apps/network-policies-egress.yml`).

## 8. Google Cast (TV)

1. FritzBox: give the Google TV a fixed address the same way as the strip (step 7.2).
2. Home Assistant: Add integration > **Google Cast**, then its options (cogwheel) >
   **Known hosts**: the TV's IP. mDNS discovery does not cross the router.
3. Text-to-speech and media from Home Assistant to the TV need the TV to fetch from
   `ha.woitzik.dev`, which is behind Authelia: expect that part not to work until a
   media bypass is decided.

## Checks after each step

```bash
# Pi: DNS secondary, VRRP, tailnet route, standbys untouched
dig +short @10.0.20.3 example.com; systemctl is-active keepalived tailscaled
docker ps --format '{{.Names}} {{.Status}}' | sort
# from a k3s node: Matter server reachable, anything else is not
curl -s -o /dev/null -w '%{http_code}\n' http://10.0.20.3:5580/health
```

## Later

- Phone commissioning through the Companion app needs the phone on the border router's
  segment. Options: a second Pi interface on the FritzBox LAN as the OTBR backbone, or
  the planned IoT VLAN Wi-Fi with the OTBR on it (ROADMAP, smart home section).
- Companion app access past Authelia (presence-based automations) is a separate
  decision.
- Back up `/mnt/ssd/thread-matter/matter-server` off the Pi once devices are
  commissioned (ROADMAP).
