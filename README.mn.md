# Cursor Bridge

[English](README.md) | Монгол

Mac-ынхаа trackpad болон keyboard-ыг Android tablet эсвэл iPhone дээр жинхэнэ
Bluetooth keyboard, mouse, touchpad шиг ашиглана.

Жижиг ESP32-S3 самбарыг Mac-д USB-ээр залгана. Tablet самбарыг **Cursor Bridge**
нэртэй энгийн Bluetooth keyboard, mouse, touchpad гэж хардаг. Mac дээрх menu bar
app таны input-ыг барьж аваад самбар руу дамжуулна. **Баруун Cmd**-г хоёр дарж
trackpad болон keyboard-ыг tablet руу шилжүүлнэ, дахин хоёр дарж Mac руу буцаана.

Tablet дээр юу ч суулгахгүй, Mac-ын shortcut, тохиргоо ч өөрчлөгдөхгүй.

```
 Mac trackpad + keyboard
          |
          v
 Cursor Bridge.app  --USB serial-->  ESP32-S3  --Bluetooth LE HID-->  tablet эсвэл утас
 (menu bar, event tap)               (firmware)                       (keyboard, mouse,
                                                                       touchpad)
```

> Төлөв: эхний шат. **macOS 27** (27.2 дээр шалгасан) дээр Android 14 tablet
> болон iPhone-той ажиллаж байгаа (харна уу: [Шалгасан төхөөрөмж](#шалгасан-төхөөрөмж)),
> гэхдээ дутуу талууд бий. Найдахаасаа өмнө
> [Мэдэгдэж буй асуудал, хязгаарлалт](#мэдэгдэж-буй-асуудал-хязгаарлалт)-ыг уншина уу.

## Боломжууд

- **Hotkey-ээр шилжих.** Баруун Cmd-г хоёр дарж удирдлагыг tablet руу шилжүүлж,
  буцаана. Tablet ашиглаж байх хооронд Mac-ын pointer байрандаа үлдэнэ.
- **Бүрэн keyboard.** Tablet mode-д Cmd+Tab болон бусад shortcut зэрэг бүх
  товч tablet руу явна. Cmd нь Android-ын Meta товч болдог тул Android-ын өөрийн
  shortcut-ууд ажиллана. Media товч (дуу, play/pause) ч ажиллана.
- **Mac шиг pointer.** Pointer нь Mac-ын өөрийн хурдатгалаар хөдөлнө. App нь
  төхөөрөмжийн (Android эсвэл iPhone) нэмэлт хурдатгалыг тэглэдэг тул хоёр
  хурдатгал давхардахгүй. iOS дээр Mac-ын дэлгэцийг хөндлөн туулах хөдөлгөөн
  утасны дэлгэцийг мөн хөндлөн туулна.
- **Зөөлөн хоёр хуруугаар scroll.** Mac дээрх хоёр хурууны scroll tablet дээр
  virtual touchpad дээрх хоёр хуруу болж очдог. Tablet жинхэнэ touchpad-тай
  адилхан scroll, fling хийнэ (Android 14 ба түүнээс шинэ).
- **Pinch zoom.** Trackpad дээрх pinch нь touchpad дээр хоёр хуруу холдох,
  ойртох хөдөлгөөн болно. Zoom хийх эсэх нь tablet дээрх app-аас хамаарна.
- **Fail-safe.** Самбар эсвэл tablet хариу өгөхөө больвол удирдлага 1.5 секунд
  орчимд Mac руу буцна. Tablet холбогдоогүй үед tablet mode асахгүй, оронд нь
  Mac дуугарна.
- **Саад болохгүй.** Menu bar icon нь зөвхөн app-ыг асааж, унтраана. App
  login хийхэд өөрөө асаж, самбарыг автоматаар олно.

## Хэрэгцээт зүйлс

### Hardware

| Эд анги | Тайлбар |
|---|---|
| Native USB-тэй ESP32-S3 самбар | **Waveshare ESP32-S3-Zero** дээр хөгжүүлсэн. GPIO 21 дээрх WS2812 LED төлөвийг харуулна: цэнхэр анивчвал advertising, тогтмол цэнхэр бол холбогдсон. Бусад ESP32-S3 самбар `kLedPin`-ийг өөрчлөөд ажиллана |
| USB-C кабель | Data дамжуулдаг кабель |
| Apple silicon-той Mac | App зөвхөн arm64-д build хийгддэг |

### Software, library

| Бүрэлдэхүүн | Ашигласан хувилбар |
|---|---|
| [PlatformIO](https://platformio.org/), [pioarduino](https://github.com/pioarduino/platform-espressif32) `espressif32` platform | 55.03.31 |
| [Arduino-ESP32](https://github.com/espressif/arduino-esp32) core (TinyUSB CDC) | 3.3.0 |
| [NimBLE-Arduino](https://github.com/h2zero/NimBLE-Arduino) (BLE HID) | 2.6.0 |
| Swift, Xcode Command Line Tools (Xcode хэрэггүй) | Swift 6.3 |
| macOS framework: AppKit, CoreGraphics (event tap), IOKit (USB serial хайх), ServiceManagement (login item) | |
| Python 3, зөвхөн standard library (test tool) | |

## Дэмжигдсэн систем

### Mac тал

| Систем | Төлөв |
|---|---|
| macOS 27, Apple silicon | Ажилладаг. macOS 27.2 дээр хөгжүүлж шалгасан |
| macOS 13–26, Apple silicon | Ажиллах ёстой (deployment target нь macOS 13), шалгаагүй |
| Intel Mac | Build хийгддэггүй. Туршихын тулд `mac/build.sh` доторх `-target`-ыг өөрчилнө |
| Windows / Linux-ээс удирдах | Дэмжихгүй |

### Төхөөрөмжийн тал (удирдах төхөөрөмж)

| Систем | Keyboard, mouse, media товч | Хоёр хуруугаар touchpad scroll |
|---|---|---|
| Android 14 ба шинэ | Тийм (шалгасан) | Тийм (шалгасан) |
| Android 13 ба хуучин | Ажиллах ёстой, шалгаагүй | Шалгаагүй. Төхөөрөмж touchpad-ыг үл тоовол app wheel scroll руу шилжинэ |
| iPadOS / iOS | iPhone дээр ажилладаг (шалгасан), iPad шалгаагүй. Pointer-т AssistiveTouch асаалттай байх шаардлагатай | Үгүй. App автоматаар wheel scroll руу шилжинэ (firmware 12+, iPhone дээр шалгасан) |
| Windows, Linux, ChromeOS | Энгийн BLE keyboard, mouse шиг ажиллах ёстой, шалгаагүй | Баталгаагүй. Доорх touchpad-ын тайлбарыг үзнэ үү |

### Шалгасан төхөөрөмж

- Apple silicon-той Mac, macOS 27.2
- Android 14 tablet (Linux kernel 5.15)
- iPhone
- Waveshare ESP32-S3-Zero

## Repository-ийн бүтэц

```
firmware/   ESP32-S3 firmware (PlatformIO, Arduino, NimBLE)
mac/        Menu bar app (Swift, Command Line Tools-оор build хийнэ); app icon-ыг make_icon.swift үүсгэнэ
tools/      esp_test.py: firmware-ыг USB serial-аар шууд удирдана
docs/       knowledge.md (design-ын тэмдэглэл, хүндээр олсон баримтууд), зураг
AGENTS.md   Coding agent-д зориулсан тэмдэглэл (CLAUDE.md үүн рүү заадаг)
.claude/skills/flash-and-install/   Agent skill: самбарыг flash хийх, app суулгах
```

## Суулгах

### 1. Firmware flash хийх

```bash
cd firmware
pio run -t upload
```

Firmware нь native USB CDC (TinyUSB) ашигладаг бөгөөд **Cursor Bridge** нэрээр
харагдана. Mac app самбарыг энэ нэрээр нь олдог.

Энэ firmware аль хэдийн ажиллаж байгаа самбарыг дахин flash хийх:

1. App-аас гарна, учир нь app serial port-ыг эзэлдэг.
2. Port-ыг 1200 baud-аар нээнэ. Самбар bootloader руу дахин асаж, шинэ
   `/dev/cu.usbmodem*` port болж харагдана.
3. Тэр шинэ port руу upload хийнэ.
4. Үүний дараа самбар bootloader-т үлдвэл esptool-ын `--after watchdog-reset`-ээр
   reset хийнэ.

### 2. Төхөөрөмжийг pair хийх

Tablet дээр Bluetooth тохиргоог нээгээд **Cursor Bridge**-тэй pair хийнэ. Pairing
нь "Just Works" аргаар явагддаг тул код оруулах шаардлагагүй.

### 3. Mac app-ыг build хийж суулгах

```bash
cd mac
./build.sh install
```

Дараа нь app-д input харах зөвшөөрөл өгнө: System Settings > Privacy & Security >
Accessibility, **Cursor Bridge**-ийг нэмээд асаана.

App өөрийгөө login item болгон бүртгэдэг.

Icon юуг харуулдаг, хэрхэн ашиглахыг [Menu bar icon](#menu-bar-icon)-оос үзнэ үү.

### Дахин build хийхэд Accessibility зөвшөөрлийг хадгалах

macOS зөвшөөрлийг app-ын code signature-тэй холбодог. Ad-hoc signing нь build
бүрт signature-ыг өөрчилдөг тул дахин build хийх бүрийн дараа app-ыг
Accessibility жагсаалтаас хасаад дахин нэмэх хэрэгтэй болдог.

Үүнээс сэргийлэхийн тулд login keychain-д `Cursor Bridge Signing` нэртэй
self-signed code signing certificate үүсгэнэ. Keychain Access дотор
Certificate Assistant > Create a Certificate-ыг сонгоод Certificate Type-ыг
**Code Signing** болгоно. Ийм certificate байвал `build.sh` түүнийг автоматаар
ашиглана. Өөр нэртэй certificate ашиглах бол:

```bash
SIGN_IDENTITY="My Signing Name" ./build.sh install
```

## Хэрэглэх

### Hotkey

**Баруун Cmd товчийг хоёр дарж** trackpad, keyboard-ыг төхөөрөмж рүү шилжүүлнэ.
Дахин хоёр дарж Mac руу буцаана.

- Дарах бүр 0.35 секундээс богино байх ёстой, хоёр дахь дарах нь эхнийхээс хойш
  0.45 секундэд багтах ёстой.
- Зөвхөн **баруун** Cmd тооцогдоно. Зүүн Cmd, мөн өөр товчтой хамт дарсан баруун
  Cmd (жишээ нь баруун Cmd+Tab) нь энгийн shortcut хэвээр.
- Hotkey-ийн дарсан товч төхөөрөмж рүү явахгүй. Tablet mode-д баруун Cmd-г өөр
  товчтой хамт дарсан үед л төхөөрөмж рүү явна.
- Төхөөрөмж холбогдоогүй бол hotkey юу ч хийхгүй, Mac дуугарна.
- Tablet mode-д байх үед самбар эсвэл төхөөрөмж хариу өгөхөө больвол удирдлага
  1.5 секунд орчимд Mac руу өөрөө буцна.
- Hotkey-ийг одоогоор өөрчлөх боломжгүй.

### Menu bar icon

| Icon | Төлөв |
|---|---|
| <img src="docs/images/icon-ready.png" width="48" alt="keyboard"> | Асаалттай, бэлэн: самбар, төхөөрөмж хоёулаа холбогдсон |
| <img src="docs/images/icon-tablet-mode.png" width="48" alt="tablet"> | Tablet mode: input төхөөрөмж рүү явж байна |
| <img src="docs/images/icon-waiting.png" width="48" alt="keyboard with ellipsis"> | Асаалттай, хүлээж байна: самбар эсвэл төхөөрөмж холбогдоогүй, эсвэл Accessibility зөвшөөрөл алга |
| <img src="docs/images/icon-off.png" width="48" alt="keyboard with a slash"> | Унтраалттай: app hotkey-ийг тоохгүй, юу ч барихгүй |

- Icon дээр **зүүн click** хийж app-ыг асааж, унтраана. Accessibility зөвшөөрөл
  байхгүй бол click нь зөвшөөрлийн тохиргоог нээнэ.
- **Баруун click** хийж гарна. Цэсний мөр нь "Гарах" гэсэн монгол бичигтэй.

### Юу хаашаа явдаг

| Үйлдэл | Үр дүн |
|---|---|
| Tablet mode-д trackpad, click, keyboard | Tablet руу явна |
| Tablet mode-д хоёр хуруугаар scroll | Tablet дээр touchpad scroll, tablet-ын өөрийн fling-тэй |
| Tablet mode-д pinch | Tablet дээр touchpad pinch (зөвхөн touchpad-тай төхөөрөмж, бусдад хаягдана) |
| Tablet mode-д Cmd+Tab, Cmd+Space болон бусад shortcut | Tablet боловсруулна (Cmd = Meta) |
| Escape | Android-ын Back |

### Тохиргоо

Тохиргооны цонх байхгүй. App асахдаа `local.cursorbridge` defaults domain-аас
дараах key-үүдийг уншина:

| Key | Default | Утга |
|---|---|---|
| `pointerScale` | 1.0 | Pointer-ын зайны үржүүлэгч |
| `iosPointerScale` | 1.0 | Touchpad дэмждэггүй төхөөрөмжийн (iOS) pointer-ын зайны үржүүлэгч, дэлгэцийн харьцаат хөдөлгөөн дээр нэмэгдэнэ |
| `iosWheelSubdivisions` | 1 | Тэдгээр төхөөрөмж дээрх нэг notch-ийн wheel unit (iOS high-resolution multiplier-ийг үл тоодог) |
| `iosInvertScroll` | true | Тэдгээр төхөөрөмж өөрсдөө natural scrolling хийдэг тул wheel-ийн чиглэлийг эргүүлнэ |
| `linearizePointer` | true | Төхөөрөмжийн pointer хурдатгалыг тэглэнэ: Android-ын муруй, эсвэл iOS дээр хэмжсэн муруй дээр нэмээд хөдөлгөөнийг Mac-ын дэлгэцтэй харьцаатай болгоно |
| `touchpadScroll` | true | Төхөөрөмж дэмждэг бол virtual touchpad-аар scroll хийнэ. false болговол үргэлж mouse wheel алхам илгээнэ |
| `touchUnitsPerPoint` | 4.0 | Mac-ын нэг scroll point-д ногдох touchpad-ын зай (40 unit = 1 mm) |
| `scrollSpeed` | 1.0 | Scroll-ын зайны үржүүлэгч |
| `wheelSubdivisions` | 16 | Нэг notch дахь high-resolution wheel алхам (зөвхөн wheel mode) |
| `pointsPerNotch` | 40 | Нэг wheel notch-д ногдох Mac scroll point (зөвхөн wheel mode) |
| `linearizeScroll` | true | Android-ын wheel хурдатгалыг тэглэнэ (зөвхөн wheel mode, зөвхөн төхөөрөмж touchpad ашигладаг үед) |

**Төхөөрөмж тус бүрийн автомат mode (firmware 12+).** Touchpad driver-тай
төхөөрөмж (Android) холбогдохдоо touchpad-ын feature report-уудыг уншдаг,
touchpad-ыг үл тоодог төхөөрөмж (iOS) уншдаггүй. Самбар аль уншилт болсныг
мэдээлдэг бөгөөд tablet mode асахад app дараахыг сонгоно:

- touchpad уншсан: touchpad scroll, Android-ын хурдатгалын нөхөлт
- уншаагүй: wheel scroll, Android-ын нөхөлтгүй

Хуучин firmware-тэй үед app төхөөрөмжийг Android гэж үздэг.

Жишээ (дараа нь app-ыг дахин асаана):

```bash
defaults write local.cursorbridge touchpadScroll -bool false
```

Log нь `~/Library/Logs/CursorBridge.log`-д бий.

## Хэрхэн ажилладаг

- **Mac app.** CoreGraphics event tap өөрийн thread дээр ажиллана. Tablet mode-д
  keyboard, pointer, scroll event-уудыг залгиж, самбар руу жижиг serial frame
  болгон илгээнэ. Pointer mouse-аас салж, нуугдана. USB I/O бүхэлдээ тусдаа
  queue дээр ажилладаг тул самбар гацсан ч Mac-ын input хөлдөхгүй.
- **Firmware.** Самбар USB CDC-ээр frame уншаад BLE HID report илгээнэ.
  - Report-ууд жижиг queue-д хүлээж, BLE stack-д зай гармагц явна. Юу ч
    блоклогдохгүй.
  - Pointer-ын хөдөлгөөнийг connection interval бүрт нэг report болгон
    нэгтгэнэ. Самбар төхөөрөмжөөс 7.5 ms interval хүсдэг (iPhone 30 ms хэвээр үлддэг).
  - Mac 1.5 секунд чимээгүй болвол watchdog дарагдсан товчнуудыг суллана.
- **HID descriptor.** Descriptor дараах report-уудтай:
  1. Keyboard
  2. 16-bit X/Y, high-resolution wheel, хэвтээ pan-тай mouse
     (Resolution Multiplier = 16)
  3. Consumer control
  4. Windows Precision Touchpad форматтай хоёр хуруут touchpad
- **Хоёр хуруугаар scroll.** Хуруу тань trackpad дээр байх хооронд app touchpad
  дээр хоёр virtual хуруу хөдөлгөнө. Хуруугаа өргөхөд virtual хуруунууд мөн
  өргөгдөж, төхөөрөмж өөрөө fling хийнэ. Mac-ын momentum event-уудыг үл тооно.

### Serial protocol

Frame бүр `0xA5, type, len, payload..., xor(type, len, payload)` хэлбэртэй.

| Type | Чиглэл | Payload |
|---|---|---|
| `0x01` keyboard | Mac-аас самбар руу | modifiers, reserved, 6 key code |
| `0x02` mouse | Mac-аас самбар руу | buttons, dx int16, dy int16, wheel int8, pan int8 |
| `0x03` consumer | Mac-аас самбар руу | usage uint16 (0 = суллах) |
| `0x04` release | Mac-аас самбар руу | байхгүй: бүгдийг суллана |
| `0x05` touch | Mac-аас самбар руу | finger mask, x0, y0, x1, y1 (uint16) |
| `0x10` ping | Mac-аас самбар руу | байхгүй: самбар status-аар хариулна |
| `0x80` status | Самбараас Mac руу | connected, firmware version, connection interval, dropped report, сүүлийн disconnect reason, auth state, host caps (төхөөрөмж аль touchpad feature report уншсан), PHY, сүүлийн status-аас хойших report queue-ийн хамгийн их гүн |

`tools/esp_test.py` app-гүйгээр туршихад frame шууд илгээнэ:

```bash
python3 tools/esp_test.py status
python3 tools/esp_test.py type "hello"
```

## Цаашдын төлөвлөгөө

Төлөвлөсөн, хараахан эхлээгүй:

- **Windows 10/11-ийг төхөөрөмж болгох.** Keyboard, mouse ажиллах ёстой;
  touchpad-д хүчинтэй Precision Touchpad certificate хэрэгтэй.
- **iPad.** Шалгаагүй. iOS-ын pointer муруйг iPhone дээр хэмжсэн.
- **Firmware watchdog**: самбар хариу өгөхөө больвол өөрөө дахин асдаг болгох.
- Тохируулж болдог hotkey.
- `defaults`-ын оронд жижиг тохиргооны цонх.

## Мэдэгдэж буй асуудал, хязгаарлалт

### Суулгах, pair хийх

- **Төхөөрөмж HID descriptor-ыг cache хийдэг.** Android descriptor-ыг bond
  тус бүрээр хадгалдаг. Firmware-ын report map өөрчлөгдсөн бол төхөөрөмж дээр
  **Cursor Bridge**-ийг forget хийгээд дахин pair хийх ёстой, эс бөгөөс шинэ
  боломжууд (заримдаа хуучин нь ч) ажиллахгүй.
- **Android-ын Bluetooth stack гацаж болно.** Bluetooth-ын системийн update эсвэл
  олон удаа дахин pair хийсний дараа tablet заримдаа "connecting" дээр үлдэж,
  input төхөөрөмж үүсгэдэггүй. Tablet-ыг restart хийхэд засагдсан. Restart-ын
  дараа Bluetooth тохиргоонд **Cursor Bridge** дээр нэг дарах шаардлагатай байж
  магадгүй.
- **Нэг удаад нэг төхөөрөмж.** Самбар нэг төхөөрөмжтэй холбогдоно. Солихын тулд
  одоогийн төхөөрөмж дээр Bluetooth-ыг унтраах эсвэл disconnect хийнэ. Шилжих
  UI байхгүй.
- **Pairing-ийн хамгаалалт сул.** Pairing нь "Just Works" (bonded, LE Secure
  Connections, гэхдээ MITM хамгаалалтгүй). Pair хийх үед ойр байгаа хүн онолын
  хувьд таслан авч болзошгүй. Итгэлтэй газар pair хийнэ үү.
- **Mac дээрх ямар ч програм төхөөрөмж дээр бичиж чадна.** Самбарын serial
  port-ыг нээсэн ямар ч local програм pair хийсэн төхөөрөмж рүү товч илгээж
  чадна.
- **Дахин build хийхэд Accessibility зөвшөөрөл алга болно**, тогтвортой
  certificate-аар sign хийгээгүй бол (дээрхийг үзнэ үү).
- **Developer ID-аар sign хийгээгүй, notarize хийгээгүй.** App-ыг өөрөө build
  хийх хэрэгтэй. Татаж авсан build-ыг Gatekeeper блоклоно.
- **Самбар гацаж болно.** Ховор тохиолдолд firmware хариу өгөхөө больдог ч USB
  port нь харагдсан хэвээр байдаг; энэ үед 1200 baud reset ажиллахгүй. Самбарыг
  салгаад дахин залгана. App өөрөө дахин холбогдоно.
- **Дахин flash хийх нь төвөгтэй.** 1200 baud reset хэрэгтэй, самбар заримдаа
  watchdog reset хийх хүртэл ROM bootloader-т үлддэг.

### Input

- **Тогтмол hotkey.** Шилжүүлэх товч нь баруун Cmd-г хоёр дарах бөгөөд
  өөрчлөх боломжгүй. Баруун Cmd товчгүй keyboard шилжүүлж чадахгүй.
- **Mac-ын системийн gesture Mac руу явсаар байна.** Tablet mode-д гурав,
  дөрвөн хуруугаар swipe хийх (Mission Control, desktop солих) баригдахгүй.
  Тэдгээр нь Mac дээр ажиллаж, дамжуулагдахгүй. Pinch дамжуулагдана.
- **Pinch зөвхөн touchpad-тай төхөөрөмж (Android) дээр ажиллана.** Android 14
  touchpad pinch-ийг pinch gesture гэж ангилдаг; үүнийг боловсруулдаггүй app
  zoom хийхгүй. Маш урт pinch touchpad-ын хязгаарт хүрээд шинэ pinch эхлүүлнэ.
- **Зарим товч дамжуулагддаггүй.** fn/Globe-ыг macOS өөрөө ашигладаг тул үл
  тооно. Caps Lock нэг дарж суллах байдлаар явна. Товч удаан дарахад давтах нь
  төхөөрөмжийн өөрийн auto-repeat-аас ирнэ.
- **Enter-ийн үйлдэл app-аас хамаарна.** Самбар стандарт Enter товч илгээдэг.
  Зарим messaging app илгээхийн оронд шинэ мөр оруулдаг бөгөөд илгээх товчны
  хослол байдаггүй. Бусад app (WhatsApp, Telegram, Google Messages) "Enter to
  send" тохиргоотой.
- **Cmd+Enter нь Android-ын Home.** Android-ын өөрийн Meta shortcut-ууд
  үйлчилдэг. Энэ нь bridge-ийн алдаа биш, системийн shortcut.

### Pointer, scroll

- **Pointer хурдатгалын нөхөлт Android-ын default утгыг тооцдог.** Default
  pointer хурд дээрх Android-ын default velocity муруйг (low 500, high 3000,
  acceleration 3) буцаадаг. Өөр утгатай төхөөрөмж, OEM skin, эсвэл pointer
  хурдыг өөрчилсөн үед мэдрэмж өөр байна. iOS дээр iPhone-ын default Tracking
  Speed дээр нүдээр хэмжсэн муруйг ашигладаг; өөр Tracking Speed эсвэл iPad
  дээр мэдрэмж өөр байна (`iosPointerScale`-ыг тохируулна).
- **Wheel mode үсэрч хөдөлдөг.** Android дээр mouse wheel scroll өөрийн
  хурдатгалтай, BLE report-уудыг бөөнөөр хүргэдэг. Wheel mode (Android 13 ба
  хуучин, iOS дээр ашиглагддаг) үсэрсээр байж болно. Android 14 ба шинэ дээр
  touchpad mode үүнээс сэргийлдэг.
- **Touchpad scroll-ын онцлог:**
  - Хоёр хуруугаар маш богино хүрэлтийг өргөхөөс өмнө дор хаяж 0.3 секунд
    барьдаг, ингэснээр төхөөрөмж үүнийг хоёр хуруугаар tap (right click) гэж
    уншихгүй.
  - Маш урт нэг scroll virtual touchpad-ын ирмэгт хүрч болно. Тэгэхэд хуруунууд
    өргөгдөж дахин тавигдах тул fling тасарч болно.
  - Scroll-ын чиглэл төхөөрөмжийн touchpad-ын "reverse scrolling" тохиргоог
    дагана.
  - Fling нь Mac-ынх биш төхөөрөмжийнх тул гулсалт арай өөр мэдрэгдэнэ.
- **Төхөөрөмж тус бүрийн mode нь таамаг дээр суурилдаг.** Системийг таньж
  мэдэхээс биш, төхөөрөмж touchpad-ын feature report-уудыг уншсан эсэхээс
  хамаардаг. Tablet mode асах үед шийдэгддэг; төхөөрөмж холбогдсоноос хойш
  секунд орчмын дотор tablet mode асаавал Android дээр wheel mode сонгогдож
  болох бөгөөд tablet mode-ыг дахин асаах хүртэл тэр хэвээр байна. Эдгээр
  report-ыг уншдаг Android бус систем (Windows, desktop Linux) Android-ын
  нөхөлтийн муруйг авна. Үүнийг өөрчлөхийн тулд `touchpadScroll` эсвэл
  `linearizePointer`-ыг false болгоно.

### Touchpad descriptor

- Windows Precision Touchpad certificate report бүхэлдээ тэг. Энэ нь Linux-ын
  `hid-multitouch` driver mouse collection-ыг хадгалахын тулд байгаа; үүнгүй бол
  Android mouse pointer-оо алддаг. Windows touchpad-ыг Precision Touchpad гэж
  хүлээн авахгүй байх магадлалтай.

### Mac app

- **Private API.** App background-д байх үед pointer-ыг нуухад CoreGraphics-ын
  private call (`CGSSetConnectionProperty`) ашигладаг. Ирээдүйн macOS хувилбар
  үүнийг эвдэж болзошгүй.
- **Тохиргооны цонх байхгүй.** Тохиргоог зөвхөн `defaults`-аар өөрчилдөг бөгөөд
  app-ыг дахин асаасны дараа үйлчилнэ.
- **Log хязгааргүй томордог**, `~/Library/Logs/CursorBridge.log`-д. Зөвхөн
  төлөвийн өөрчлөлтийг бичдэг, дарсан товчийг бичдэггүй.

## License

MIT. [LICENSE](LICENSE)-ыг үзнэ үү.
