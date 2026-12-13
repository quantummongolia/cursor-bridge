# Knowledge base

Facts learned while building Cursor Bridge that the code does not explain on
its own. Each entry says what was observed and what the design does about it.
Test hardware: an Apple silicon Mac on macOS 27.2, an Android 14 tablet
(Linux 5.15), an iPhone, a Waveshare ESP32-S3-Zero.

## Android input

- **HID descriptor is cached per bond.** After a report map change the device
  keeps using the old descriptor until it forgets the device and pairs again.
  Symptoms range from new reports being ignored to a missing pointer.
- **Pointer acceleration.** Android 14 applies its own velocity curve to
  relative mouse motion: low 500, high 3000 counts/s, acceleration 3, at
  pointer speed 0. The Mac app inverts it (`linPointer`, a `WheelLinearizer` with those values, in `InputCapture.swift`), so only the
  Mac's curve applies. Other values (OEM skins, a changed pointer speed) break
  the inversion.
- **Wheel acceleration.** Android's wheel curve is low 15, high 50 notches/s,
  acceleration 4, and it accepts fractional high-resolution steps (half a notch
  scrolls). Android measures speed from event arrival times, and BLE delivers
  reports in batches, so two reports landing together look very fast and get
  boosted. That is why wheel mode stays jumpy, and why two-finger scrolling
  moved to a virtual touchpad.
- **Virtual touchpad.** A digitizer "Touch Pad" collection with
  `INPUT_PROP_POINTER` is classified by Android 14 as `TOUCHPAD` and handled by
  its gestures library: two-finger moves become smooth scrolls with a native
  fling. The Scan Time field becomes `MSC_TIMESTAMP`, which keeps velocity
  correct despite BLE batching.
- **hid-multitouch drops the mouse.** When a device has a touchpad, Linux's
  `hid-multitouch` ignores the Mouse application collection unless the device
  is in the Win8 class. The Win8 class needs a feature report with usage
  `0xFF0000C5`, report size 8, count 256 (the PTP certificate blob, zeros here).
  With it, the driver exports all collections. Media keys then appear on the
  keyboard input device, not a separate "Consumer Control" device.
- **Sticky-finger timeout.** In the Win8 class, contacts that get no report for
  about 100 ms are released. The firmware repeats the touch report every 40 ms
  while fingers are down.
- **Two-finger tap is a right click.** Very short two-finger touches are held
  for at least 0.3 s before lifting.
- **Enter is per app.** The board sends a standard `KEY_ENTER` (verified at the
  kernel input layer). Whether Enter sends a message is each app's choice.
  Numpad Enter, Alt+Enter, Ctrl+Enter and Shift+Enter were tried in one app
  that inserts new lines, and none of them sent.
- **Cmd+Enter is Home.** Meta+Enter is an Android system shortcut.
- **Telling Android from iOS (firmware 12).** Linux `hid-multitouch`
  reads the contact-count feature and the `0xFF0000C5` blob with GET_REPORT when
  it creates the input device, which reaches the board as GATT reads of those
  characteristics. A host that ignores digitizers should not read them. The
  board records the reads per connection and reports them in the status; the
  Mac app uses them to choose touchpad or wheel scrolling. To verify on a new
  device: connect, wait a second, run `tools/esp_test.py status` and look at
  "host read touchpad". Verified on the Android 14 tablet: both reads arrive
  within a second of connecting (the HID host logs two `onGetReport` calls).
  Verified on an iPhone too: it does not read them, so the app picks wheel mode.
- **iPhone pointer and wheel.** With AssistiveTouch the iPhone adds its own
  pointer acceleration. Halving Mac motion in the app (tried) made the pointer
  worse: small moves fall into the iPhone's slow range and get quantized.
  iOS has no switch to turn the acceleration off (only Tracking Speed), so the
  app cancels it (`IOSPointerLinearizer`). Measured on an iPhone at the default
  tracking speed: pin the pointer to the left edge, move a fixed number of
  counts at a fixed rate (reports every 10 ms), read the stop position as a
  percent of screen width. Gain in percent of width per count: 0.167 at 100 and
  300 counts/s, 0.30 at 800, 0.58 at 2000, 0.63 at 4000 (flat at the slow
  end, saturating at the fast end). The app turns Mac motion into a wanted
  speed in percent of the Mac screen width per second and sends the count rate
  iOS maps to that speed, so crossing the Mac screen crosses the phone screen
  and only the Mac's own curve remains. `iosPointerScale` multiplies on top;
  2.5 felt right on the test iPhone (pure screen proportion felt too slow).
  Readings were by eye (about 5% each); re-measure if a different Tracking
  Speed is set or for an iPad.
  The iPhone appears to ignore the wheel resolution multiplier and scrolls a
  full step per wheel unit, so 1/16-notch units were 16 times too fast; the
  app sends whole notches (`iosWheelSubdivisions` = 1). It also applies
  natural scrolling to wheel input, so Mac deltas arrive reversed; the app
  flips them (`iosInvertScroll`).

## Bluetooth LE

- **Connection interval.** Android picks 30–50 ms by default, which makes
  pointer motion arrive in bursts. After authentication the firmware asks for
  7.5–11.25 ms and retries a few times; the test tablet settled on 11.25 ms.
  Even then about 1% of reports arrive 65–80 ms late. Firmware 13 asks for a
  fixed 7.5 ms first, and the test tablet accepted it. The reason: the device
  draws the pointer once per display frame, and only whole connection events
  arrive, so an event rate close to the frame rate (11.25 ms is 89 Hz) beats
  against it and shows as a periodic hitch. Firmware 13 also asks for the 2M
  PHY and raises TX power to 15 dBm, to cut air time and retransmissions.
  The test tablet stayed on the 1M PHY.
  An iPhone accepted the 2M PHY but kept a 30 ms interval: Apple's accessory
  guidelines want a minimum that is a multiple of 15 ms and a maximum at least
  15 ms above it (or both 15 ms). Firmware 14 falls back to Apple-compatible
  requests (11.25–26.25 ms, then 15/15 ms) when 7.5 ms is refused; the iPhone
  then settled on 15 ms.
- **Touch reports are coalesced.** A finger move that is still waiting in the
  queue is replaced by the newer one, so scrolling never queues up latency.
  Touch-downs and lifts are always sent.
- **Never block on notify.** `notify()` fails when the stack's buffers are full.
  A version that retried in a loop with delays stopped servicing USB, so the
  Mac's writes backed up. Reports now wait in small queues, drained from
  `loop()` whenever the stack has room.
- **Put the name in the advertisement.** With the name only in the scan
  response, one tablet's "pair new device" list showed nothing: it listed the
  device as nameless and hid it.
- **Android's HID host can get stuck.** After a Bluetooth system update and
  repeated re-pairing, the device connected and encrypted but its HID host
  stayed in "connecting" (no input devices created, then a 0x16 disconnect).
  Restarting the device fixed it. The board reported 0x16, which means its
  own BLE host ended the link (not the tablet), so the cause may be on the
  board side. Once more, after a rename and re-pair, the first pairing ended
  the same way and left no bond on the tablet; pairing again worked without a
  restart. After a restart, tapping the device once in
  Bluetooth settings may be needed to reconnect.
- **Reconnects on its own.** In normal operation a bonded device reconnects
  within a few seconds after the board reboots.

## USB and the board

- **Use TinyUSB CDC, not USB-Serial-JTAG.** In JTAG mode, macOS opening the port
  toggled the control lines and dropped the chip into download mode. The
  firmware builds with `ARDUINO_USB_MODE=0` and `ARDUINO_USB_CDC_ON_BOOT=1`.
- **First connection prompt.** macOS asks to allow a new USB accessory the
  first time; until the user allows it, the port does not appear.
- **The firmware can hang.** Once, after hours of idle, the board stopped
  answering: the USB port stayed enumerated, but status pings, the 1200-baud
  touch and esptool all got no data. Unplugging and plugging it back in fixed
  it, and the app reconnected by itself. Cause unknown; a task watchdog that
  reboots the board would recover without a replug.
- **Reflash path.** 1200-baud touch, upload to the bootloader port, then
  `--after watchdog-reset`. A plain hard reset can leave the chip in ROM.
  The `flash-and-install` skill has the full sequence.

## Mac app

- **Incident: frozen clicks.** An early version ran the event tap on the main
  thread and wrote to the serial port synchronously. When the board stalled,
  the tap stalled with it: the cursor moved but clicks did nothing anywhere.
  Since then:
  - the tap has its own thread
  - serial I/O runs on a private queue with a bounded backlog
  - tablet mode ends whenever the link stops answering
  - tablet mode cannot start while the device is disconnected
- **Accessibility follows the signature.** Ad-hoc signing changes the code
  signature on every build, and the grant is lost. The user must remove the
  entry and add it again; toggling does not help. A stable signing identity
  (`SIGN_IDENTITY` in `build.sh`) keeps the grant. On macOS 27 the list is
  under Privacy & Security, and the pane's title differs from older releases.
- **SF Symbols differ by release.** `keyboard.badge.exclamationmark` does not
  exist on macOS 27; the code silently fell back to the plain keyboard, so the
  "waiting" state looked like "ready". The app now uses
  `keyboard.badge.ellipsis`. Check new symbol names with
  `NSImage(systemSymbolName:)` on the target release.
- **Event timestamps.** `CGEvent.timestamp` is not reliably nanoseconds on
  Apple silicon, and synthetic events carry 0. Speed estimates use
  `ProcessInfo.systemUptime`.
- **Scroll phases.** Event field 99 is the scroll phase (1 began, 2 changed,
  4 ended, 8 cancelled, 128 may-begin); field 123 is the momentum phase.
  Momentum events are dropped in touchpad mode, because the device makes its
  own fling.
- **Pinch.** A trackpad pinch reaches the event tap as gesture events
  (CGEvent types 29/30); `NSEvent(cgEvent:)` turns the magnify ones into
  `.magnify` with a phase and a per-event magnification. The app scales the
  distance between the two virtual fingers by `1 + magnification` per event.
  Other gesture events are passed through, so Mac swipes keep working.
- **Hotkey.** Right Cmd arrives as `flagsChanged` with key code 0x36 and NX
  device bit 0x10. Right Cmd is held back until it is combined with another key,
  so hotkey taps never reach the device.
- **The cursor can escape tablet mode.** Rarely, the Mac cursor became visible
  and followed the trackpad while input still went to the tablet: the window
  server had dropped the detach or the hide. Cause unknown. The tap now checks
  the real cursor position (`CGEvent(source: nil).location`) four times a
  second; if the cursor left its parked spot, it detaches, warps back, re-hides
  (show then hide, to keep the hide count at one) and logs "cursor escaped".
  Do not use the motion event's own `location` for this: while detached it
  keeps advancing, and a first version that used it warped the cursor several
  times a second, and every warp pauses mouse input for about 0.25 s. The fix
  is capped at three times per tablet-mode session for the same reason.
- **Hidden cursor in the background** needs the private
  `CGSSetConnectionProperty(..., "SetsCursorInBackground", true)` before
  `CGDisplayHideCursor`.

## Not yet verified

- iPadOS, Android 13 or older, Windows, Linux and ChromeOS as the controlled
  device.
- macOS 13 to 26 (the app targets 13 but was only run on 27).
