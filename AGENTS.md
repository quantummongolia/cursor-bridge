# Cursor Bridge: notes for coding agents

A Mac menu bar app captures trackpad and keyboard input and sends it over USB
serial to an ESP32-S3. The board presents itself to a phone or tablet as a BLE
HID keyboard, mouse and two-finger touchpad. Start with `README.md` for the user
view. This file holds what the code and README do not tell you.

## Ground rules

- **Public repository.** Write only generic facts: no personal names, emails,
  usernames, home paths, IP or Bluetooth addresses, device serials, account or
  app-usage details. Describe test hardware by class ("an Android 14 tablet").
- **The user's input devices are live.** The event tap can take over the Mac's
  keyboard and trackpad. Run synthetic input (posting CGEvents, toggling tablet
  mode from a script) only after the user agrees, and keep the fail-safe
  intact: tablet mode must end as soon as `SerialLink.healthy` is false.
- **The device's screen is private.** Read device UI or logs (`uiautomator dump`,
  `logcat`, screenshots) only after telling the user exactly what will be read
  and getting a yes; filter on the device side, and delete copies afterwards.
- **Commits:** Conventional Commits, in English.

## Build, flash, install

Use the `flash-and-install` skill (`.claude/skills/flash-and-install/SKILL.md`):
it has the reflash sequence, which a plain `pio run -t upload` does not cover
once the firmware is running.

## Change checklist

- **HID report map changed** (`kReportMap` in `firmware/src/main.cpp`): bump
  `kFwVersion`, and tell the user the device must forget **Cursor Bridge** and
  pair again. Android caches the descriptor per bond; until re-pairing, new
  reports are ignored or the device misbehaves.
- **Serial protocol changed:** update both ends (`firmware/src/main.cpp`,
  `mac/Sources/SerialLink.swift`), `tools/esp_test.py`, and the table in
  `README.md`.
- **Mac app rebuilt:** without a stable signing identity the Accessibility
  grant breaks on every build (see README). The user then has to remove and
  re-add the app in System Settings; toggling the switch is not enough.
- **Event tap code:** the tap runs on its own thread and must never wait on I/O.
  All serial work goes through `SerialLink`'s private queue.

## Knowledge base

`docs/knowledge.md` records hard-won facts: Android input internals,
BLE behaviour, past incidents and why the design is what it is. Read it before
changing pointer or scroll handling, the HID descriptor, or the serial/BLE
send path, and add to it when you learn something that cost real debugging.
