---
name: flash-and-install
description: Flash the ESP32-S3 firmware and build/install the Mac app. Use when flashing or reflashing the board, uploading firmware, installing or rebuilding the Mac app, or when the board seems stuck in the bootloader.
---

# Flash and install

Firmware lives in `firmware/` (PlatformIO), the app in `mac/`. Run steps from
the repository root. PlatformIO's own Python and esptool live under
`~/.platformio`:

```bash
PIO=~/.platformio/penv/bin/pio
PY=~/.platformio/penv/bin/python
ESPTOOL=~/.platformio/packages/tool-esptoolpy/esptool.py
```

## Flash the firmware

1. **Build.** `(cd firmware && $PIO run)`. Done when it prints `[SUCCESS]`.
2. **Free the port.** The app holds the serial port: `pkill -x CursorBridge`.
   Done when `pgrep -x CursorBridge` prints nothing.
3. **Find the port.** `ls /dev/cu.usbmodem*`. The running firmware is the
   USB device named "Cursor Bridge". A blank or never-flashed board is
   already in the ROM bootloader: skip step 4 and upload to its port.
4. **Enter the bootloader** with a 1200-baud touch on the running port:
   ```bash
   $PY -I -c "import serial,time; s=serial.Serial('$PORT',1200); time.sleep(0.2); s.close()"
   ```
   Done when, after about 3 s, a new `/dev/cu.usbmodem*` port appears (the
   bootloader, e.g. `/dev/cu.usbmodem101`).
5. **Upload.** `(cd firmware && $PIO run -t upload --upload-port $BOOT_PORT)`.
   Done on `[SUCCESS]`.
6. **Start the app firmware.** A plain hard reset can leave the chip in ROM,
   so reset through the watchdog:
   ```bash
   $PY $ESPTOOL --chip esp32s3 -p $BOOT_PORT --after watchdog-reset read_mac
   ```
7. **Verify.** After about 8 s: `python3 tools/esp_test.py status`. Done when it
   prints the new firmware version (`kFwVersion`). "tablet connected" also shows
   whether the paired device reconnected on its own.
8. **Restart the app** if it was running: `open "/Applications/Cursor Bridge.app"`.

If the HID report map changed, tell the user to forget **Cursor Bridge** on
the device and pair again before judging the result.

## Build and install the Mac app

1. `(cd mac && ./build.sh install)`. Done when it prints
   `installed: /Applications/Cursor Bridge.app`.
2. Read the last lines of `~/Library/Logs/CursorBridge.log`. Done when the
   newest launch shows `trusted=true` and `event tap start: true`.
   - `trusted=false` after a rebuild means the signature changed. If `build.sh`
     printed `using ad-hoc signing`, ask the user to remove **Cursor Bridge**
     from System Settings > Privacy & Security > Accessibility with the minus
     button and add it again. Toggling the existing entry does not work.
   - A stable identity avoids this: `SIGN_IDENTITY="<name>" ./build.sh install`.
