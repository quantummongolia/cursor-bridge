// Cursor Bridge: USB serial (from the Mac) -> BLE HID keyboard + mouse (to the tablet).
// Board: Waveshare ESP32-S3-Zero.
//
// Host -> ESP frame:  0xA5 | type | len | payload[len] | xor(type, len, payload)
//   0x01 KEYBOARD  8 bytes: modifiers, reserved, key1..key6      (HID boot layout)
//   0x02 MOUSE     7 bytes: buttons, dx int16 LE, dy int16 LE, wheel int8, pan int8
//   0x03 CONSUMER  2 bytes: usage uint16 LE (0 = release)
//   0x04 RELEASE   0 bytes: release every key and button
//   0x05 TOUCH     9 bytes: finger mask (bit0, bit1), x0, y0, x1, y1 uint16 LE (touchpad units)
//   0x10 PING      0 bytes: ESP answers with STATUS; also feeds the stuck-key watchdog
// ESP -> host frame:
//   0x80 STATUS   10 bytes: connected (0/1), firmware version, BLE conn interval uint16 LE (x1.25 ms),
//                  dropped report count (mod 256), last disconnect reason, auth state (0/1/2),
//                  host caps (bit0: host read the touchpad caps feature, bit1: host read the Win8 blob),
//                  PHY (1 = 1M, 2 = 2M), deepest report queue since the previous status

#include <Arduino.h>
#include <NimBLEDevice.h>
#include <NimBLEHIDDevice.h>

static const char*   kDeviceName = "Cursor Bridge";
static const uint8_t kFwVersion  = 13;
// Touchpad (two-finger scroll) collection. Off until it is proven on the tablet.
#ifndef ENABLE_TOUCHPAD
#define ENABLE_TOUCHPAD 1
#endif
static const int     kLedPin     = 21;      // onboard WS2812
static const uint32_t kWatchdogMs = 1500;   // release held keys if the host goes silent
static const uint32_t kMouseMinIntervalMs = 7; // coalesce mouse motion; at least one BLE interval apart

enum : uint8_t { RID_KEYBOARD = 1, RID_MOUSE = 2, RID_CONSUMER = 3, RID_MULTIPLIER = 4,
                 RID_TOUCH = 5, RID_TOUCH_CAPS = 6, RID_TOUCH_BLOB = 7 };
enum : uint8_t {
  T_KEYBOARD = 0x01, T_MOUSE = 0x02, T_CONSUMER = 0x03, T_RELEASE = 0x04, T_TOUCH = 0x05,
  T_PING = 0x10, T_STATUS = 0x80, SYNC = 0xA5,
};

static const uint8_t kReportMap[] = {
  // Keyboard, report 1
  0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x85, RID_KEYBOARD,
  0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01,
  0x75, 0x01, 0x95, 0x08, 0x81, 0x02,                   // modifiers
  0x95, 0x01, 0x75, 0x08, 0x81, 0x01,                   // reserved
  0x95, 0x05, 0x75, 0x01, 0x05, 0x08, 0x19, 0x01, 0x29, 0x05, 0x91, 0x02, // LEDs
  0x95, 0x01, 0x75, 0x03, 0x91, 0x01,
  0x95, 0x06, 0x75, 0x08, 0x15, 0x00, 0x26, 0xFF, 0x00,
  0x05, 0x07, 0x19, 0x00, 0x2A, 0xFF, 0x00, 0x81, 0x00, // 6 keys
  0xC0,
  // Mouse, report 2
  0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, 0x85, RID_MOUSE, 0x09, 0x01, 0xA1, 0x00,
  0x05, 0x09, 0x19, 0x01, 0x29, 0x05, 0x15, 0x00, 0x25, 0x01,
  0x95, 0x05, 0x75, 0x01, 0x81, 0x02,                   // 5 buttons
  0x95, 0x01, 0x75, 0x03, 0x81, 0x01,
  0x05, 0x01, 0x09, 0x30, 0x09, 0x31, 0x16, 0x01, 0x80, 0x26, 0xFF, 0x7F,
  0x75, 0x10, 0x95, 0x02, 0x81, 0x06,                   // X, Y int16
  // High-resolution wheel: a Resolution Multiplier of 16 makes each wheel
  // unit 1/16 of a notch, so trackpad scrolling is smooth.
  0xA1, 0x02,                                           // Collection (Logical)
  0x85, RID_MULTIPLIER, 0x09, 0x48, 0x15, 0x00, 0x25, 0x01, 0x35, 0x01, 0x45, 0x10,
  0x75, 0x02, 0x95, 0x01, 0xB1, 0x02,                   //   Feature: vertical multiplier
  0x85, RID_MOUSE, 0x35, 0x00, 0x45, 0x00,
  0x09, 0x38, 0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x01, 0x81, 0x06, // wheel
  0xC0,
  0xA1, 0x02,                                           // Collection (Logical)
  0x85, RID_MULTIPLIER, 0x09, 0x48, 0x15, 0x00, 0x25, 0x01, 0x35, 0x01, 0x45, 0x10,
  0x75, 0x02, 0x95, 0x01, 0xB1, 0x02,                   //   Feature: horizontal multiplier
  0x35, 0x00, 0x45, 0x00, 0x75, 0x04, 0x95, 0x01, 0xB1, 0x01, // padding
  0x85, RID_MOUSE,
  0x05, 0x0C, 0x0A, 0x38, 0x02, 0x15, 0x81, 0x25, 0x7F,
  0x75, 0x08, 0x95, 0x01, 0x81, 0x06,                   // horizontal pan
  0xC0,
  0xC0, 0xC0,
  // Consumer control, report 3
  0x05, 0x0C, 0x09, 0x01, 0xA1, 0x01, 0x85, RID_CONSUMER,
  0x15, 0x00, 0x26, 0xFF, 0x03, 0x19, 0x00, 0x2A, 0xFF, 0x03,
  0x75, 0x10, 0x95, 0x01, 0x81, 0x00,
  0xC0,
#if ENABLE_TOUCHPAD
  // Touchpad, report 5: two fingers, used only for two-finger scrolling so the
  // tablet scrolls (and flings) the way it does with a real touchpad.
  // 200 x 200 mm, 40 units per mm.
  0x05, 0x0D, 0x09, 0x05, 0xA1, 0x01, 0x85, RID_TOUCH,
#define FINGER \
  0x05, 0x0D, 0x09, 0x22, 0xA1, 0x02, \
  0x09, 0x42, 0x09, 0x47, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x02, 0x81, 0x02, \
  0x95, 0x06, 0x81, 0x03, \
  0x09, 0x51, 0x25, 0x0F, 0x75, 0x08, 0x95, 0x01, 0x81, 0x02, \
  0x05, 0x01, 0x26, 0x40, 0x1F, 0x75, 0x10, 0x95, 0x01, \
  0x55, 0x0E, 0x65, 0x11, 0x35, 0x00, 0x46, 0xD0, 0x07, \
  0x09, 0x30, 0x81, 0x02, 0x09, 0x31, 0x81, 0x02, \
  0x55, 0x00, 0x65, 0x00, 0x45, 0x00, \
  0xC0,
  FINGER
  FINGER
#undef FINGER
  0x05, 0x0D, 0x55, 0x0C, 0x66, 0x01, 0x10, 0x47, 0xFF, 0xFF, 0x00, 0x00,
  0x27, 0xFF, 0xFF, 0x00, 0x00, 0x75, 0x10, 0x95, 0x01, 0x09, 0x56, 0x81, 0x02, // scan time, 100 us
  0x55, 0x00, 0x65, 0x00, 0x45, 0x00,
  0x09, 0x54, 0x25, 0x02, 0x75, 0x08, 0x95, 0x01, 0x81, 0x02,                   // contact count
  0x05, 0x09, 0x09, 0x01, 0x25, 0x01, 0x75, 0x01, 0x95, 0x01, 0x81, 0x02,       // button 1
  0x95, 0x07, 0x81, 0x03,
  0x85, RID_TOUCH_CAPS, 0x05, 0x0D,
  0x09, 0x55, 0x25, 0x0F, 0x75, 0x04, 0x95, 0x01, 0xB1, 0x02,                   // contact count max
  0x09, 0x59, 0xB1, 0x02,                                                       // pad type
  // Windows Precision Touchpad certificate blob (256 bytes). Its presence makes the
  // Linux hid-multitouch driver keep the mouse collection instead of dropping it.
  0x06, 0x00, 0xFF, 0x85, RID_TOUCH_BLOB, 0x09, 0xC5, 0x15, 0x00, 0x26, 0xFF, 0x00,
  0x75, 0x08, 0x96, 0x00, 0x01, 0xB1, 0x02,
  0xC0,
#endif
};

static NimBLEServer*         gServer;
static NimBLEHIDDevice*      gHid;
static NimBLECharacteristic* gKbd;
static NimBLECharacteristic* gMouse;
static NimBLECharacteristic* gConsumer;
static NimBLECharacteristic* gTouch = nullptr;
static volatile bool gConnected = false;
static volatile uint16_t gConnHandle = 0xFFFF;
static volatile uint16_t gConnInterval = 0;   // units of 1.25 ms
static uint32_t gLastParamRequestMs = 0;
static uint8_t gParamRequests = 0;

// Held state, for the watchdog and for release-on-disconnect.
static uint8_t gKbdReport[8];
static uint8_t gButtons = 0;
static uint16_t gConsumerUsage = 0;
static uint32_t gLastHostMs = 0;

// Pending (coalesced) mouse motion.
static int32_t gDx = 0, gDy = 0, gWheel = 0, gPan = 0;
static uint32_t gLastMouseMs = 0;
static uint8_t gDropped = 0;          // reports thrown away because a queue was full
static uint8_t gLastDiscReason = 0;   // HCI reason of the last disconnect (diagnostics)
static uint8_t gAuthState = 0;        // 0 none, 1 encrypted, 2 auth failed
// Which touchpad feature reports the host has read on this connection. A host with a
// touchpad driver (Linux/Android hid-multitouch) reads them when it creates the input
// device; a host that ignores the touchpad (iOS) does not. The Mac app uses this to
// choose touchpad or wheel scrolling.
static volatile uint8_t gHostCaps = 0;
static uint8_t gPhy = 1;              // current PHY: 1 = 1M, 2 = 2M
static uint8_t gPeakQueue = 0;        // deepest report queue since the last status

// Outgoing reports wait in small queues and are sent from loop() whenever the BLE
// stack has room. Nothing here ever blocks, so the USB side is always serviced.
template <size_t N, size_t Q>
struct ReportQueue {
  uint8_t data[Q][N];
  uint8_t head = 0, count = 0;
  void clear() { head = count = 0; }
  bool empty() const { return count == 0; }
  // Overwrites the newest queued report (motion that has not left yet); false if empty.
  bool replaceNewest(const uint8_t* r) {
    if (!count) return false;
    memcpy(data[(head + count - 1) % Q], r, N);
    return true;
  }
  void push(const uint8_t* r) {
    if (count == Q) {                       // full: keep the newest state
      memcpy(data[(head + Q - 1) % Q], r, N);
      gDropped++;
      return;
    }
    memcpy(data[(head + count) % Q], r, N);
    count++;
    if (count > gPeakQueue) gPeakQueue = count;
  }
  // Tries to send the oldest report; true if the queue made progress.
  bool pump(NimBLECharacteristic* c) {
    if (!count) return false;
    if (!c->notify(data[head], N)) return false;   // stack busy, retry next loop
    head = (head + 1) % Q;
    count--;
    return true;
  }
};
static ReportQueue<8, 32> gKbdQ;
static ReportQueue<7, 32> gMouseQ;
static ReportQueue<2, 8> gConsumerQ;
static ReportQueue<16, 16> gTouchQ;

static void clearQueues() { gKbdQ.clear(); gMouseQ.clear(); gConsumerQ.clear(); gTouchQ.clear(); }

// Touchpad state
static uint8_t gTouchMask = 0;
static uint16_t gTouchXY[4] = {0, 0, 0, 0};
static uint32_t gLastTouchMs = 0;

// Queues a touchpad report. Lifted fingers are reported once with tip = 0.
static void queueTouch(uint8_t mask, uint8_t liftedMask) {
  if (!gConnected || !gTouch) return;
  uint8_t r[16];
  uint8_t* p = r;
  uint8_t count = 0;
  for (int f = 0; f < 2; f++) {
    bool down = mask & (1 << f), lifted = liftedMask & (1 << f);
    if (!down && !lifted) continue;
    p[0] = (down ? 0x01 : 0x00) | 0x02;   // tip, confidence
    p[1] = f;                              // contact id
    p[2] = (uint8_t)gTouchXY[f * 2]; p[3] = gTouchXY[f * 2] >> 8;
    p[4] = (uint8_t)gTouchXY[f * 2 + 1]; p[5] = gTouchXY[f * 2 + 1] >> 8;
    p += 6;
    count++;
  }
  while (p < r + 12) *p++ = 0;
  uint16_t scan = (uint16_t)(micros() / 100);
  r[12] = (uint8_t)scan; r[13] = scan >> 8;
  r[14] = count;
  r[15] = 0;
  // Moving fingers only: if the previous move is still waiting, replace it, so the
  // queue never builds up latency. Touch-downs and lifts are always kept.
  static uint8_t newestMask = 0xFF;      // contacts of the newest queued report; 0xFF: keep it
  bool plainMove = liftedMask == 0 && mask == newestMask;
  if (!(plainMove && gTouchQ.replaceNewest(r))) gTouchQ.push(r);
  newestMask = liftedMask ? 0xFF : mask;
  gLastTouchMs = millis();
}

static void setTouch(uint8_t mask, const uint16_t* xy) {
  if (!gTouch) return;
  uint8_t lifted = gTouchMask & ~mask;
  memcpy(gTouchXY, xy, sizeof(gTouchXY));
  if (mask == 0 && gTouchMask == 0) return;
  gTouchMask = mask;
  queueTouch(mask, lifted);
}

static void sendStatus() {
  uint16_t itvl = gConnInterval;
  uint8_t body[12] = {T_STATUS, 10, (uint8_t)(gConnected ? 1 : 0), kFwVersion,
                      (uint8_t)itvl, (uint8_t)(itvl >> 8), gDropped, gLastDiscReason, gAuthState,
                      gHostCaps, gPhy, gPeakQueue};
  gPeakQueue = 0;
  uint8_t x = 0;
  for (uint8_t b : body) x ^= b;
  uint8_t frame[1 + sizeof(body) + 1];
  frame[0] = SYNC;
  memcpy(frame + 1, body, sizeof(body));
  frame[sizeof(frame) - 1] = x;
  if (Serial.availableForWrite() >= (int)sizeof(frame)) Serial.write(frame, sizeof(frame));
}

static int16_t clamp16(int32_t v) { return v > 32767 ? 32767 : (v < -32767 ? -32767 : v); }
static int8_t clamp8(int32_t v) { return v > 127 ? 127 : (v < -127 ? -127 : v); }

static void queueMouse(uint8_t buttons, int16_t dx, int16_t dy, int8_t wheel, int8_t pan) {
  if (!gConnected) return;
  uint8_t r[7] = {buttons, (uint8_t)dx, (uint8_t)(dx >> 8), (uint8_t)dy, (uint8_t)(dy >> 8),
                  (uint8_t)wheel, (uint8_t)pan};
  gMouseQ.push(r);
}

// Moves accumulated motion into the mouse queue.
static void flushMouse() {
  while (gDx || gDy || gWheel || gPan) {
    int16_t dx = clamp16(gDx), dy = clamp16(gDy);
    int8_t w = clamp8(gWheel), p = clamp8(gPan);
    gDx -= dx; gDy -= dy; gWheel -= w; gPan -= p;
    queueMouse(gButtons, dx, dy, w, p);
  }
  gLastMouseMs = millis();
}

static void sendKeyboard() {
  if (gConnected) gKbdQ.push(gKbdReport);
}

static void sendConsumer() {
  if (!gConnected) return;
  uint8_t r[2] = {(uint8_t)gConsumerUsage, (uint8_t)(gConsumerUsage >> 8)};
  gConsumerQ.push(r);
}

static bool anythingHeld() {
  if (gButtons || gConsumerUsage || gTouchMask) return true;
  for (uint8_t b : gKbdReport) if (b) return true;
  return false;
}

static void releaseAll() {
  gDx = gDy = gWheel = gPan = 0;
  memset(gKbdReport, 0, sizeof(gKbdReport));
  gButtons = 0;
  gConsumerUsage = 0;
  clearQueues();
  if (gTouchMask) { uint8_t m = gTouchMask; gTouchMask = 0; queueTouch(0, m); }
  sendKeyboard();
  queueMouse(0, 0, 0, 0, 0);
  sendConsumer();
}

static void handleFrame(uint8_t type, const uint8_t* p, uint8_t len) {
  gLastHostMs = millis();
  switch (type) {
    case T_KEYBOARD:
      if (len != 8) return;
      memcpy(gKbdReport, p, 8);
      sendKeyboard();
      break;
    case T_MOUSE: {
      if (len != 7) return;
      uint8_t buttons = p[0];
      int16_t dx = (int16_t)(p[1] | (p[2] << 8));
      int16_t dy = (int16_t)(p[3] | (p[4] << 8));
      if (buttons != gButtons) {
        flushMouse();             // motion before the click lands where it was made
        gButtons = buttons;
        queueMouse(gButtons, dx, dy, (int8_t)p[5], (int8_t)p[6]);
        gLastMouseMs = millis();
      } else {
        gDx += dx; gDy += dy; gWheel += (int8_t)p[5]; gPan += (int8_t)p[6];
      }
      break;
    }
    case T_CONSUMER:
      if (len != 2) return;
      gConsumerUsage = p[0] | (p[1] << 8);
      sendConsumer();
      break;
    case T_RELEASE:
      releaseAll();
      break;
    case T_TOUCH: {
      if (len != 9) return;
      uint16_t xy[4];
      for (int i = 0; i < 4; i++) xy[i] = p[1 + i * 2] | (p[2 + i * 2] << 8);
      setTouch(p[0] & 0x03, xy);
      break;
    }
    case T_PING:
      sendStatus();
      break;
  }
}

// Sends queued reports while the BLE stack accepts them. Never waits.
static void pumpReports() {
  if (!gConnected) { clearQueues(); return; }
  for (int i = 0; i < 8; i++) {
    bool progress = gKbdQ.pump(gKbd);
    progress |= gConsumerQ.pump(gConsumer);
    progress |= gMouseQ.pump(gMouse);
    if (gTouch) progress |= gTouchQ.pump(gTouch);
    if (!progress) break;
  }
}

// Serial frame parser.
static void pollSerial() {
  static uint8_t buf[2 + 32];
  static uint8_t pos = 0;
  while (Serial.available()) {
    uint8_t b = Serial.read();
    if (pos == 0) {
      if (b == SYNC) pos = 1;
      continue;
    }
    buf[pos - 1] = b;
    pos++;
    if (pos == 3 && buf[1] > 32) { pos = 0; continue; }  // bad length
    if (pos >= 3 && pos == 3 + buf[1] + 1) {
      uint8_t len = buf[1], x = 0;
      for (uint8_t i = 0; i < 2 + len; i++) x ^= buf[i];
      if (x == buf[2 + len]) handleFrame(buf[0], buf + 2, len);
      pos = 0;
    }
  }
}

// Ask the tablet for a 7.5-11.25 ms connection interval, no peripheral latency.
// Without this Android tends to pick 30-50 ms, which delivers mouse motion in bursts.
static void requestFastParams() {
  if (!gServer || gConnHandle == 0xFFFF) return;
  // Fastest first: more reports per display frame, less judder.
  //   1-2: fixed 7.5 ms (Android accepts it)
  //   3-4: 7.5-11.25 ms
  //   5-6: 11.25-26.25 ms, Apple's rule for HID accessories (max >= min + 15 ms)
  //   7-8: fixed 15 ms, the other form Apple accepts; iOS otherwise stays at 30 ms
  static const uint16_t kTry[4][2] = {{6, 6}, {6, 9}, {9, 21}, {12, 12}};
  const uint16_t* t = kTry[gParamRequests / 2 < 4 ? gParamRequests / 2 : 3];
  gServer->updateConnParams(gConnHandle, t[0], t[1], 0, 300);
  gLastParamRequestMs = millis();
  gParamRequests++;
}

class ServerCallbacks : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer*, NimBLEConnInfo& info) override {
    gConnHandle = info.getConnHandle();
    gConnInterval = info.getConnInterval();
    gAuthState = 0;
    gHostCaps = 0;
    gPhy = 1;
    gParamRequests = 0;
    gLastParamRequestMs = millis();
  }
  void onAuthenticationComplete(NimBLEConnInfo& info) override {
    gConnected = info.isEncrypted();
    gAuthState = gConnected ? 1 : 2;
    gConnInterval = info.getConnInterval();
    requestFastParams();
    gServer->updatePhy(gConnHandle, BLE_GAP_LE_PHY_2M_MASK, BLE_GAP_LE_PHY_2M_MASK, 0);
    sendStatus();
  }
  void onPhyUpdate(NimBLEConnInfo&, uint8_t txPhy, uint8_t) override { gPhy = txPhy; }
  void onConnParamsUpdate(NimBLEConnInfo& info) override {
    gConnInterval = info.getConnInterval();
    sendStatus();
  }
  void onDisconnect(NimBLEServer*, NimBLEConnInfo&, int reason) override {
    gLastDiscReason = (uint8_t)(reason & 0xFF);
    gConnected = false;
    gConnHandle = 0xFFFF;
    gConnInterval = 0;
    memset(gKbdReport, 0, sizeof(gKbdReport));
    gButtons = 0;
    gConsumerUsage = 0;
    gDx = gDy = gWheel = gPan = 0;
    gTouchMask = 0;
    gHostCaps = 0;
    sendStatus();
  }
};

// Marks a feature report as read by the host. Runs on the BLE host task; the status
// goes out with the next ping answer, so nothing here touches USB.
class FeatureReadCallbacks : public NimBLECharacteristicCallbacks {
 public:
  explicit FeatureReadCallbacks(uint8_t bit) : bit_(bit) {}
  void onRead(NimBLECharacteristic*, NimBLEConnInfo&) override { gHostCaps = gHostCaps | bit_; }
 private:
  uint8_t bit_;
};

static void updateLed() {
  static uint32_t last = 0;
  static bool on = false;
  uint32_t now = millis();
  if (gConnected) {
    if (!on || now - last > 1000) { rgbLedWrite(kLedPin, 0, 0, 12); on = true; last = now; }
  } else if (now - last > 500) {
    on = !on;
    rgbLedWrite(kLedPin, 0, 0, on ? 24 : 0);
    last = now;
  }
}

void setup() {
  Serial.begin(115200);
  rgbLedWrite(kLedPin, 0, 0, 0);

  NimBLEDevice::init(kDeviceName);
  NimBLEDevice::setPower(15);   // more margin against retransmissions (late reports)
  NimBLEDevice::setDefaultPhy(BLE_GAP_LE_PHY_2M_MASK, BLE_GAP_LE_PHY_2M_MASK);
  NimBLEDevice::setSecurityAuth(true, false, true);  // bond, no MITM, secure connections
  NimBLEDevice::setSecurityIOCap(BLE_HS_IO_NO_INPUT_OUTPUT);

  gServer = NimBLEDevice::createServer();
  gServer->setCallbacks(new ServerCallbacks());
  gServer->advertiseOnDisconnect(true);

  gHid = new NimBLEHIDDevice(gServer);
  gHid->setManufacturer("Espressif");
  gHid->setPnp(0x02, 0x303A, 0x4001, 0x0100);
  gHid->setHidInfo(0x00, 0x01);
  gHid->setReportMap((uint8_t*)kReportMap, sizeof(kReportMap));
  gKbd = gHid->getInputReport(RID_KEYBOARD);
  gHid->getOutputReport(RID_KEYBOARD);  // caps-lock LED, ignored
  gMouse = gHid->getInputReport(RID_MOUSE);
  gConsumer = gHid->getInputReport(RID_CONSUMER);
#if ENABLE_TOUCHPAD
  gTouch = gHid->getInputReport(RID_TOUCH);
  uint8_t caps = 0x02;        // 2 contacts, pad type 0 (click pad)
  NimBLECharacteristic* capsChr = gHid->getFeatureReport(RID_TOUCH_CAPS);
  capsChr->setValue(&caps, 1);
  capsChr->setCallbacks(new FeatureReadCallbacks(0x01));
  static uint8_t blob[256] = {0};
  NimBLECharacteristic* blobChr = gHid->getFeatureReport(RID_TOUCH_BLOB);
  blobChr->setValue(blob, sizeof(blob));
  blobChr->setCallbacks(new FeatureReadCallbacks(0x02));
#endif
  uint8_t multiplier = 0x05;  // both multipliers at their maximum (16)
  gHid->getFeatureReport(RID_MULTIPLIER)->setValue(&multiplier, 1);
  gHid->setBatteryLevel(100);
  gServer->start();

  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  adv->setAppearance(0x03C1);  // HID keyboard
  adv->addServiceUUID(gHid->getHidService()->getUUID());
  adv->enableScanResponse(false);   // keep the name in the advertisement itself:
  adv->setName(kDeviceName);        // some tablets list only devices named there
  adv->start();
}

void loop() {
  pollSerial();

  uint32_t now = millis();
  uint32_t mouseInterval = gConnInterval ? (gConnInterval * 5 + 3) / 4 : kMouseMinIntervalMs;
  if (mouseInterval < kMouseMinIntervalMs) mouseInterval = kMouseMinIntervalMs;
  if ((gDx || gDy || gWheel || gPan) && gMouseQ.empty() && now - gLastMouseMs >= mouseInterval) flushMouse();
  // Fingers resting without motion: repeat the report so the tablet keeps them down.
  if (gTouchMask && gTouchQ.empty() && now - gLastTouchMs > 40) queueTouch(gTouchMask, 0);
  pumpReports();

  if (anythingHeld() && now - gLastHostMs > kWatchdogMs) releaseAll();

  // Retry the fast-interval request a few times if the tablet has not applied it.
  bool wantFaster = gParamRequests < 2 ? gConnInterval > 6 : gConnInterval > 9;
  if (gConnected && wantFaster && gParamRequests < 8 && now - gLastParamRequestMs > 2000)
    requestFastParams();

  updateLed();
  delay(1);
}
