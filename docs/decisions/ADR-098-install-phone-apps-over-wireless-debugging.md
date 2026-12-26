# ADR-098: Install the phone's patched apps over wireless debugging

**Date:** 2026-12-26
**Status:** Accepted. Changes the install step of ADR-097.

## Context

Every nightly build is a file Play Protect has never seen. When Obtainium installs one in
the background, Play Protect opens a "scan app" dialog and the install is dropped. Updates
therefore still needed a tap. An install through adb is scanned as well, but without a
dialog.

## Options

- **Turn Play Protect off.** Removes the scan together with the dialog.
- **Shizuku with Obtainium.** Gives an app on the phone adb rights. Its latest release
  predates Android 17 and has open bug reports and unmerged security fixes for it.
- **adb from a PC.** Only works while the PC runs.
- **adb from the cluster.** Android 17 keeps wireless debugging on in trusted networks, and
  the server VLAN already reaches the home WLAN.

## Decision

A second CronJob installs pending releases with adb over the home WLAN.

- It has its own key, paired once on the phone, in a Secret that no other workload mounts.
- The wireless debugging port changes with every restart and mDNS does not cross the VLANs,
  so the job looks for the open port in the ephemeral range. A NetworkPolicy limits it to
  the phone's address.
- Installs wait until the screen is off and the app is not playing, because an update stops
  the app.
- The checksum in the release is compared with the file on the phone, before and after.

## Trade-offs

- The key gives full debugging access to the phone. Anyone who can read Secrets in `apps`
  and reach the home WLAN could use it. It can be revoked on the phone at any time.
- Wireless debugging listens in the home WLAN permanently. It only accepts paired keys.
- The phone needs a fixed address, and a week away from home can expire the key.

## Rollback

Suspend `morphe-install`, remove `morphe@homelab` under Wireless debugging on the phone and
switch background updates for both apps on in Obtainium again.
