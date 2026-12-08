#!/usr/bin/env python3
"""Report the owner's phone as home or away to Home Assistant.

The phone mostly roams on the devolo Wi-Fi adapters, which the FritzBox host
table does not track, and HA's own devolo integration cannot reach them from a
host where the OTBR and the Matter server also hold UDP 5353. This asks both
the devolo adapters (unicast mDNS on a private socket) and the FritzBox Wi-Fi
(TR-064 association table) and feeds the result to device_tracker.see.
"""

import asyncio
import json
import logging
import os
import time
import urllib.request

from devolo_plc_api import Device
from fritzconnection import FritzConnection
from zeroconf import IPVersion
from zeroconf.asyncio import AsyncZeroconf

HA_URL = os.environ.get("HA_URL", "http://127.0.0.1:8123")
HA_TOKEN = os.environ["HA_TOKEN"]
DEV_ID = os.environ.get("DEV_ID", "handy_wlan")
MACS = {m.strip().upper() for m in os.environ["PHONE_MACS"].split(",") if m.strip()}
DEVOLO_IPS = [ip.strip() for ip in os.environ["DEVOLO_IPS"].split(",") if ip.strip()]
FRITZ_HOST = os.environ.get("FRITZ_HOST", "192.168.178.1")
FRITZ_USER = os.environ["FRITZ_USER"]
INTERVAL = int(os.environ.get("INTERVAL", "30"))
# A phone in doze can drop off Wi-Fi for a minute or two; only then report away.
AWAY_AFTER = int(os.environ.get("AWAY_AFTER", "180"))
TEXTFILE = os.environ.get("TEXTFILE", "")

log = logging.getLogger("wlan-presence")


def ha_see(location: str) -> None:
    body = json.dumps({"dev_id": DEV_ID, "location_name": location, "source_type": "router"}).encode()
    req = urllib.request.Request(
        f"{HA_URL}/api/services/device_tracker/see",
        data=body,
        headers={"Authorization": f"Bearer {HA_TOKEN}", "Content-Type": "application/json"},
    )
    urllib.request.urlopen(req, timeout=10).read()


def write_metric(ok: bool, home: bool) -> None:
    if not TEXTFILE:
        return
    tmp = f"{TEXTFILE}.{os.getpid()}"
    with open(tmp, "w") as f:
        f.write("# HELP wlan_presence_last_success_seconds Last poll where every source answered\n")
        f.write("# TYPE wlan_presence_last_success_seconds gauge\n")
        if ok:
            write_metric.last_ok = time.time()
        f.write(f"wlan_presence_last_success_seconds {getattr(write_metric, 'last_ok', 0):.0f}\n")
        f.write("# HELP wlan_presence_home 1 if the phone counts as home\n")
        f.write("# TYPE wlan_presence_home gauge\n")
        f.write(f"wlan_presence_home {int(home)}\n")
    os.replace(tmp, TEXTFILE)


class Devolo:
    def __init__(self, ip: str, azc: AsyncZeroconf) -> None:
        self.ip = ip
        self.azc = azc
        self.dev: Device | None = None

    async def stations(self) -> set[str]:
        if self.dev is None:
            dev = Device(ip=self.ip, zeroconf_instance=self.azc)
            # The default 3 s is too short over the weaker powerline links.
            dev.MDNS_TIMEOUT = 1500
            await dev.async_connect()
            # The device API object can land a moment after async_connect returns.
            for _ in range(50):
                if dev.device is not None:
                    break
                await asyncio.sleep(0.1)
            if dev.device is None:
                await dev.async_disconnect()
                raise RuntimeError("no device API answer over mDNS")
            dev.password = os.environ.get("DEVOLO_PASSWORD", "")
            self.dev = dev
        try:
            found = await self.dev.device.async_get_wifi_connected_station()
        except Exception:
            await self.close()
            raise
        return {s.mac_address.upper() for s in found}

    async def close(self) -> None:
        if self.dev is not None:
            try:
                await self.dev.async_disconnect()
            except Exception:
                pass
            self.dev = None


def fritz_associated(fc: FritzConnection) -> set[str]:
    seen = set()
    for service in fc.services:
        if not service.startswith("WLANConfiguration"):
            continue
        for mac in MACS:
            try:
                fc.call_action(service, "GetSpecificAssociatedDeviceInfo", NewAssociatedDeviceMACAddress=mac)
                seen.add(mac)
            except Exception:
                pass
    return seen


async def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    # One instance per adapter: with a shared cache the second adapter's browse
    # sees the first one's services and never queries its own.
    devolos = [Devolo(ip, AsyncZeroconf(unicast=True, ip_version=IPVersion.V4Only)) for ip in DEVOLO_IPS]
    fc = None
    last_seen = 0.0
    reported = None
    last_report = 0.0
    # Last good answer per source; a source counts while that is fresh, so one
    # slow powerline poll neither hides the phone nor blocks "away".
    answers: dict[str, tuple[float, set[str]]] = {}
    while True:
        for d in devolos:
            try:
                answers[d.ip] = (time.time(), await d.stations())
            except Exception as e:
                log.warning("devolo %s: %s", d.ip, e)
        try:
            if fc is None:
                fc = await asyncio.to_thread(FritzConnection, address=FRITZ_HOST, user=FRITZ_USER, password=os.environ["FRITZ_PASSWORD"], timeout=10)
            answers["fritzbox"] = (time.time(), await asyncio.to_thread(fritz_associated, fc))
        except Exception as e:
            fc = None
            log.warning("fritzbox: %s", e)

        fresh = {k: v for k, (ts, v) in answers.items() if time.time() - ts <= 4 * INTERVAL}
        all_ok = len(fresh) == len(devolos) + 1
        seen: set[str] = set().union(*fresh.values()) if fresh else set()

        now = time.time()
        if MACS & seen:
            # Gaps shorter than AWAY_AFTER are invisible otherwise; they are what
            # AWAY_AFTER has to be tuned against.
            if last_seen and now - last_seen > 2 * INTERVAL:
                log.info("phone seen again after %.0fs", now - last_seen)
            last_seen = now
        # Never report away while any source is stale.
        if MACS & seen:
            state = "home"
        elif all_ok and now - last_seen >= AWAY_AFTER:
            state = "not_home"
        else:
            state = reported or "home"

        # HA can come back from a restart with this tracker reset to not_home;
        # re-sending every minute keeps that window short.
        if state != reported or now - last_report > 60:
            try:
                await asyncio.to_thread(ha_see, state)
                if state != reported:
                    log.info("phone %s", state)
                reported, last_report = state, now
            except Exception as e:
                all_ok = False
                log.warning("home assistant: %s", e)
        write_metric(all_ok, state == "home")
        await asyncio.sleep(INTERVAL)


if __name__ == "__main__":
    asyncio.run(main())
