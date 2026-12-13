# Cursor Bridge

English | [Монгол](README.mn.md)

Use your Mac's own trackpad and keyboard on an Android tablet or an iPhone, as if
they were a real Bluetooth keyboard, mouse and touchpad.

You plug a small ESP32-S3 board into the Mac over USB. The tablet sees the board
as an ordinary Bluetooth keyboard, mouse and touchpad named **Cursor Bridge**. A
menu bar app on the Mac captures your input and forwards it to the board.
Double-tap **right Cmd** to send the trackpad and keyboard to the tablet, and
double-tap it again to bring them back to the Mac.

Nothing is installed on the tablet, and no Mac shortcut or setting is changed.

```
 Mac trackpad + keyboard
          |
          v
 Cursor Bridge.app  --USB serial-->  ESP32-S3  --Bluetooth LE HID-->  tablet or phone
 (menu bar, event tap)               (firmware)                       (keyboard, mouse,
                                                                       touchpad)
```

> Status: early stage. It works today on **macOS 27** (tested on 27.2) with an
> Android 14 tablet and an iPhone (see [Tested with](#tested-with)), but it has rough edges. Read
> [Known issues and limitations](#known-issues-and-limitations) before you rely
> on it.

## Features

- **Hotkey switch.** Double-tap right Cmd to move control to the tablet and
  back. The Mac pointer stays where it was while you use the tablet.
- **Full keyboard.** In tablet mode every key goes to the tablet, including
  Cmd+Tab and other shortcuts. Cmd becomes Android's Meta key, so Android's own
  shortcuts keep working. Media keys (volume, play/pause) work too.
- **Mac pointer feel.** Pointer motion follows the Mac's own acceleration curve.
  The app cancels the device's extra pointer acceleration (Android's, or the
  iPhone's) so the two don't stack. On iOS, crossing the Mac screen crosses the
  phone screen.
- **Smooth two-finger scrolling.** Mac two-finger scrolls reach the tablet as two
  fingers on a virtual touchpad. The tablet scrolls and flings exactly as it does
  with a real touchpad (Android 14 or newer).
- **Pinch to zoom.** A trackpad pinch becomes two touchpad fingers moving apart
  or together. Whether it zooms depends on the app on the tablet.
- **Fail-safe.** If the board or the tablet stops answering, control returns to
  the Mac within about 1.5 s. Tablet mode will not start while the tablet is
  disconnected; the Mac beeps instead.
- **Out of the way.** A menu bar icon that only turns the app on or off. It
  starts at login and finds the board automatically.

## Materials

### Hardware

| Part | Notes |
|---|---|
| ESP32-S3 board with native USB | Developed on a **Waveshare ESP32-S3-Zero**. Its onboard WS2812 LED on GPIO 21 shows the state: blinking blue means advertising, solid blue means connected. Other ESP32-S3 boards work if you change `kLedPin` |
| USB-C cable | Data-capable |
| Mac with Apple silicon | The app is built for arm64 only |

### Software and libraries

| Component | Version used |
|---|---|
| [PlatformIO](https://platformio.org/) with the [pioarduino](https://github.com/pioarduino/platform-espressif32) `espressif32` platform | 55.03.31 |
| [Arduino-ESP32](https://github.com/espressif/arduino-esp32) core (TinyUSB CDC) | 3.3.0 |
| [NimBLE-Arduino](https://github.com/h2zero/NimBLE-Arduino) (BLE HID) | 2.6.0 |
| Swift with the Xcode Command Line Tools (no Xcode needed) | Swift 6.3 |
| macOS frameworks: AppKit, CoreGraphics (event tap), IOKit (USB serial discovery), ServiceManagement (login item) | |
| Python 3, standard library only (test tool) | |

## Supported systems

### Mac side

| System | Status |
|---|---|
| macOS 27, Apple silicon | Works. Developed and tested on macOS 27.2 |
| macOS 13 to 26, Apple silicon | Should work (the deployment target is macOS 13), not tested |
| Intel Macs | Not built. Change `-target` in `mac/build.sh` to try |
| Windows / Linux as the input source | Not supported |

### Device side (what you control)

| System | Keyboard, mouse, media keys | Two-finger touchpad scroll |
|---|---|---|
| Android 14 or newer | Yes (tested) | Yes (tested) |
| Android 13 or older | Expected to work, not tested | Not tested. The app falls back to wheel scrolling if the device ignores the touchpad |
| iPadOS / iOS | Works on an iPhone (tested); iPad not tested. The pointer needs AssistiveTouch turned on | No. The app switches to wheel scrolling automatically (firmware 12+, detection verified on iPhone) |
| Windows, Linux, ChromeOS | Expected to work as a normal BLE keyboard and mouse, not tested | Not guaranteed. See the touchpad notes below |

### Tested with

- A Mac with Apple silicon, macOS 27.2
- An Android 14 tablet (Linux kernel 5.15)
- An iPhone
- Waveshare ESP32-S3-Zero

## Repository layout

```
firmware/   ESP32-S3 firmware (PlatformIO, Arduino, NimBLE)
mac/        Menu bar app (Swift, built with the Command Line Tools); app icon from make_icon.swift
tools/      esp_test.py: drive the firmware directly over USB serial
docs/       knowledge.md (design notes and hard-won facts), images
AGENTS.md   Notes for coding agents (CLAUDE.md points here)
.claude/skills/flash-and-install/   Agent skill: flash the board, install the app
```

## Setup

### 1. Flash the firmware

```bash
cd firmware
pio run -t upload
```

The firmware uses native USB CDC (TinyUSB) and enumerates as **Cursor Bridge**.
The Mac app finds the board by that name.

To reflash a board that is already running this firmware:

1. Quit the app, because it holds the serial port.
2. Open the port at 1200 baud. This reboots the board into the bootloader, which
   shows up as a new `/dev/cu.usbmodem*` port.
3. Upload to that new port.
4. If the board stays in the bootloader afterwards, reset it with esptool's
   `--after watchdog-reset`.

### 2. Pair the device

On the tablet, open Bluetooth settings and pair with **Cursor Bridge**. Pairing
uses "Just Works": there is no code to enter.

### 3. Build and install the Mac app

```bash
cd mac
./build.sh install
```

Then allow the app to see your input: System Settings > Privacy & Security >
Accessibility, add **Cursor Bridge** and turn it on.

The app registers itself as a login item.

See [Menu bar icon](#menu-bar-icon) for what the icon shows and how to use it.

### Keeping the Accessibility permission across rebuilds

macOS ties the permission to the app's code signature. Ad-hoc signing changes
that signature on every build, so after each rebuild you have to remove the app
from the Accessibility list and add it again.

To avoid this, create a self-signed code signing certificate named
`Cursor Bridge Signing` in your login keychain. In Keychain Access, use
Certificate Assistant > Create a Certificate, with Certificate Type set to
**Code Signing**. `build.sh` uses it automatically when it exists. To use a
certificate with a different name:

```bash
SIGN_IDENTITY="My Signing Name" ./build.sh install
```

## Usage

### Hotkey

**Double-tap the right Cmd key** to move the trackpad and keyboard to the device.
Double-tap it again to bring them back to the Mac.

- Each tap must be shorter than 0.35 s, and the second tap must come within
  0.45 s of the first.
- Only the **right** Cmd key counts. Left Cmd, and right Cmd used together with
  another key (for example right Cmd+Tab), are ordinary shortcuts.
- The taps themselves are not sent to the device. In tablet mode, right Cmd
  reaches the device only once you press it together with another key.
- If the device is not connected, the hotkey does nothing and the Mac beeps.
- If the board or the device stops answering while you are in tablet mode,
  control comes back to the Mac by itself within about 1.5 s.
- The hotkey cannot be changed yet.

### Menu bar icon

| Icon | State |
|---|---|
| <img src="docs/images/icon-ready.png" width="48" alt="keyboard"> | On and ready: the board and the device are connected |
| <img src="docs/images/icon-tablet-mode.png" width="48" alt="tablet"> | Tablet mode: input is going to the device |
| <img src="docs/images/icon-waiting.png" width="48" alt="keyboard with ellipsis"> | On, but waiting: no board, no device connected, or no Accessibility permission |
| <img src="docs/images/icon-off.png" width="48" alt="keyboard with a slash"> | Off: the app ignores the hotkey and captures nothing |

- **Left-click** the icon to turn the app on or off. If the Accessibility
  permission is missing, the click opens the permission settings instead.
- **Right-click** it to quit. The menu item is labelled in Mongolian: "Гарах".

### What goes where

| Action | Result |
|---|---|
| Trackpad, clicks, keyboard in tablet mode | Go to the tablet |
| Two-finger scroll in tablet mode | Touchpad scroll on the tablet, with the tablet's own fling |
| Pinch in tablet mode | Touchpad pinch on the tablet (touchpad devices only; dropped otherwise) |
| Cmd+Tab, Cmd+Space and other shortcuts in tablet mode | Handled by the tablet (Cmd = Meta) |
| Escape | Android Back |

### Settings

There is no settings window. The app reads these keys at launch from the
`local.cursorbridge` defaults domain:

| Key | Default | Meaning |
|---|---|---|
| `pointerScale` | 1.0 | Pointer distance multiplier |
| `iosPointerScale` | 2.5 | Pointer distance multiplier for devices without touchpad support (iOS), on top of the screen-proportional mapping |
| `iosWheelSubdivisions` | 1 | Wheel units per notch on those devices (iOS ignores the high-resolution multiplier) |
| `iosInvertScroll` | true | Flip wheel direction on those devices, which apply their own natural scrolling |
| `linearizePointer` | true | Cancel the device's pointer acceleration: Android's curve, or on iOS a measured curve plus scaling so motion is proportional to the Mac screen |
| `touchpadScroll` | true | Scroll through the virtual touchpad when the device supports it. Set to false to always send mouse-wheel steps |
| `touchUnitsPerPoint` | 4.0 | Touchpad distance per Mac scroll point (40 units = 1 mm) |
| `scrollSpeed` | 1.0 | Scroll distance multiplier |
| `wheelSubdivisions` | 16 | High-resolution wheel steps per notch (wheel mode only) |
| `pointsPerNotch` | 40 | Mac scroll points per wheel notch (wheel mode only) |
| `linearizeScroll` | true | Cancel Android's wheel acceleration (wheel mode only, only when the device uses the touchpad) |

**Automatic per-device mode (firmware 12+).** A device with a touchpad driver
(Android) reads the touchpad's feature reports when it connects; a device
that ignores the touchpad (iOS) does not. The board reports which reads
happened, and when tablet mode starts the app picks:

- touchpad read: touchpad scrolling and the Android acceleration compensation
- not read: wheel scrolling, no Android compensation

With older firmware the app assumes an Android device.

Example (restart the app afterwards):

```bash
defaults write local.cursorbridge touchpadScroll -bool false
```

The log is in `~/Library/Logs/CursorBridge.log`.

## How it works

- **Mac app.** A CoreGraphics event tap runs on its own thread. In tablet mode
  it swallows keyboard, pointer and scroll events and sends them to the board as
  small serial frames. The pointer is detached from the mouse and hidden. All
  USB I/O runs on a separate queue, so a stuck board cannot freeze the Mac's
  input.
- **Firmware.** The board reads frames over USB CDC and sends BLE HID reports.
  - Reports wait in small queues and go out whenever the BLE stack has room.
    Nothing blocks.
  - Pointer motion is coalesced to one report per connection interval. The board
    asks the device for a 7.5 ms interval; an iPhone settles on 15 ms.
  - A watchdog releases held keys if the Mac goes silent for 1.5 s.
- **HID descriptor.** The descriptor holds these reports:
  1. Keyboard
  2. Mouse with 16-bit X/Y, a high-resolution wheel and horizontal pan
     (Resolution Multiplier = 16)
  3. Consumer control
  4. Two-finger touchpad in the Windows Precision Touchpad format
- **Two-finger scroll.** While your fingers are on the trackpad, the app moves
  two virtual fingers on the touchpad. When you lift them, the virtual fingers
  lift too and the device does its own fling. The Mac's momentum events are
  ignored.

### Serial protocol

Each frame is `0xA5, type, len, payload..., xor(type, len, payload)`.

| Type | Direction | Payload |
|---|---|---|
| `0x01` keyboard | Mac to board | modifiers, reserved, 6 key codes |
| `0x02` mouse | Mac to board | buttons, dx int16, dy int16, wheel int8, pan int8 |
| `0x03` consumer | Mac to board | usage uint16 (0 = release) |
| `0x04` release | Mac to board | none: release everything |
| `0x05` touch | Mac to board | finger mask, x0, y0, x1, y1 (uint16) |
| `0x10` ping | Mac to board | none: the board answers with status |
| `0x80` status | board to Mac | connected, firmware version, connection interval, dropped reports, last disconnect reason, auth state, host caps (which touchpad feature reports the device read), PHY, deepest report queue since the last status |

`tools/esp_test.py` sends frames directly, for testing without the app:

```bash
python3 tools/esp_test.py status
python3 tools/esp_test.py type "hello"
```

## Roadmap

Planned, not started yet:

- **Windows 10/11 as the device.** Keyboard and mouse should work; the touchpad
  needs a valid Precision Touchpad certificate.
- **iPad.** Not tested. The iOS pointer curve was measured on an iPhone.
- **A firmware watchdog** that restarts the board when it stops answering.
- A configurable hotkey.
- A small settings window instead of `defaults`.

## Known issues and limitations

### Setup and pairing

- **The device caches the HID descriptor.** Android stores the descriptor per
  bond. After any firmware change to the report map, the device must forget
  **Cursor Bridge** and pair again, or new features (and sometimes old ones)
  will not work.
- **Android's Bluetooth stack can get stuck.** After a Bluetooth system update
  or repeated re-pairing, the tablet sometimes stays in "connecting" and never
  creates the input devices. Restarting the tablet fixed it. After a restart you
  may have to tap **Cursor Bridge** in Bluetooth settings once.
- **One device at a time.** The board connects to one device. To switch, turn
  off Bluetooth or disconnect on the current device first. There is no
  switching UI.
- **Weak pairing security.** Pairing is "Just Works" (bonded, LE Secure
  Connections, but no MITM protection). Someone nearby during pairing could in
  theory intercept it. Pair in a trusted place.
- **Any Mac program can type on your device.** Any local program that opens the
  board's serial port can send keystrokes to the paired device.
- **Accessibility permission resets on rebuild** unless you sign with a stable
  certificate (see above).
- **Not signed with a Developer ID and not notarized.** You have to build the app
  yourself. A downloaded build would be blocked by Gatekeeper.
- **The board can hang.** Rarely, the firmware stops answering while its USB
  port stays visible; the 1200-baud reset does not work then. Unplug the board
  and plug it in again. The app reconnects by itself.
- **Reflashing is fiddly.** It needs the 1200-baud reset, and the board
  sometimes stays in the ROM bootloader until a watchdog reset.

### Input

- **Fixed hotkey.** The switch is a double tap of right Cmd and cannot be
  changed. Keyboards without a right Cmd key cannot switch.
- **Mac system gestures still go to the Mac.** In tablet mode, three- and
  four-finger swipes (Mission Control, switching desktops) are not captured.
  They act on the Mac and are not forwarded. Pinch is forwarded.
- **Pinch works only on touchpad devices (Android).** Android 14 classifies
  touchpad pinches as pinch gestures; apps that do not handle them will not
  zoom. A very long pinch runs out of touchpad and starts a new pinch.
- **Some keys are not forwarded.** fn/Globe is ignored, because macOS uses it
  itself. Caps Lock is sent as a single press and release. Key repeat comes from
  the device's own auto-repeat.
- **Enter behavior depends on the app.** The board sends a standard Enter key.
  Some messaging apps insert a new line instead of sending, and offer no
  key combination that sends. Other apps (WhatsApp, Telegram, Google
  Messages) have an "Enter to send" setting.
- **Cmd+Enter is Android Home.** Android's own Meta shortcuts apply. This is a
  system shortcut, not a bug in the bridge.

### Pointer and scrolling

- **Pointer acceleration compensation assumes Android defaults.** It undoes
  Android's default pointer velocity curve (low 500, high 3000, acceleration 3)
  at the default pointer speed. On devices or OEM skins with other values, or
  with a changed pointer speed, the feel will differ. On iOS it uses a curve
  measured by eye on an iPhone at the default Tracking Speed; a different
  Tracking Speed, or an iPad, will feel different (tune `iosPointerScale`).
- **Wheel mode is jumpy.** On Android, mouse-wheel scrolling has its own
  acceleration, and BLE delivers reports in batches. Wheel mode (used on Android
  13 and older, and on iOS) can still jump. Touchpad mode avoids this on Android
  14 or newer.
- **Touchpad scroll caveats:**
  - Very short two-finger touches are held for at least 0.3 s before lifting,
    so the device doesn't read them as a two-finger tap (right click).
  - A very long single scroll can run off the edge of the virtual touchpad. The
    fingers are then lifted and placed again, which can interrupt the fling.
  - The scroll direction follows the device's own touchpad "reverse scrolling"
    setting.
  - The fling is the device's, not the Mac's, so coasting feels slightly
    different.
- **Per-device mode is a heuristic.** It relies on
  whether the device read the touchpad's feature reports, not on knowing the
  system. It is decided when tablet mode starts; entering tablet mode within
  about a second of the device connecting may pick wheel mode on Android until
  tablet mode is toggled again. A non-Android system that reads those reports
  (Windows, desktop Linux) gets Android's compensation curves. Set
  `touchpadScroll` or `linearizePointer` to false to override.

### Touchpad descriptor

- The Windows Precision Touchpad certificate report is all zeros. It is there so
  that Linux's `hid-multitouch` driver keeps the mouse collection; without it,
  Android loses the mouse pointer. Windows will likely not accept the touchpad
  as a Precision Touchpad.

### Mac app

- **Private API.** Hiding the pointer while the app is in the background uses a
  private CoreGraphics call (`CGSSetConnectionProperty`). A future macOS release
  could break it.
- **No settings window.** Settings are changed only with `defaults` and take
  effect after a restart of the app.
- **The log grows without limit** in `~/Library/Logs/CursorBridge.log`. It
  records state changes only, not keystrokes.

## License

MIT. See [LICENSE](LICENSE).
