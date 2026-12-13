import AppKit
import CoreGraphics

/// Watches input with a CGEventTap. Detects the right-Cmd double tap, and in
/// tablet mode swallows every keyboard/mouse event and forwards it to the ESP32.
///
/// The tap runs on its own thread and never waits on anything, and it gives
/// input back to the Mac as soon as the link to the tablet stops answering.
final class InputCapture {
    private let link: SerialLink
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var tapRunLoop: CFRunLoop?

    private(set) var tabletMode = false
    /// Asked (on the tap thread) whether tablet mode may start.
    var canEnter: () -> Bool = { false }
    /// Called on the main queue after tablet mode starts or ends; the Bool says
    /// whether a requested switch was refused.
    var onModeChange: ((Bool) -> Void)?

    // Right-Cmd double-tap detection
    private static let rightCmdKeycode: Int64 = 0x36
    private static let tapMaxHold: TimeInterval = 0.35
    private static let doubleTapWindow: TimeInterval = 0.45
    private var rcmdDownAt: Date?
    private var rcmdUsedInCombo = false
    private var lastRcmdTap = Date.distantPast

    // State sent to the tablet
    private var mods: UInt8 = 0
    private var keys: [UInt8] = []
    private var buttons: UInt8 = 0
    private var rcmdPending = false        // right Cmd held, not yet forwarded (may be a hotkey tap)
    private var fracX = 0.0, fracY = 0.0
    private var scrollY = 0.0, scrollX = 0.0
    /// Multiplies trackpad motion (Mac points -> tablet pixels).
    var pointerScale = 1.0
    /// For devices that ignore the touchpad (iOS): pointer multiplier, and whether to
    /// flip wheel direction (iOS applies its own natural scrolling on top of the Mac's).
    var iosPointerScale = 2.5
    var iosInvertScroll = true
    /// iOS ignores the high-resolution wheel multiplier and scrolls a full step per
    /// wheel unit, so send whole notches there.
    var iosWheelSubdivisions = 1.0
    /// Cancels the device's pointer acceleration (Android or iOS), so only the Mac's own curve applies.
    var linearizePointer = true
    private var linPointer = WheelLinearizer(low: 500, high: 3000, accel: 3)
    /// iOS: cancels its pointer acceleration and scales motion so that crossing the
    /// Mac screen crosses the device screen.
    private var linIOS = IOSPointerLinearizer()
    /// Width in points of the Mac display the cursor is parked on.
    private var macScreenWidth = 1512.0
    /// Multiplies scroll distance.
    var scrollSpeed = 1.0
    /// Wheel units per notch: 16 with the firmware's high-resolution wheel, 1 without.
    var wheelSubdivisions = 16.0
    /// Mac scroll points that make one wheel notch on the tablet.
    var pointsPerNotch = 40.0
    /// Cancels Android's wheel acceleration per axis.
    var linearizeScroll = true
    private var linY = WheelLinearizer(), linX = WheelLinearizer()
    /// Sends trackpad scrolling as two fingers on the ESP's touchpad (smooth, with
    /// the tablet's own fling) instead of wheel steps.
    var touchpadScroll = true
    /// Touchpad units (40 per mm) per Mac scroll point.
    var touchUnitsPerPoint = 4.0
    /// Whether the connected device uses the ESP's touchpad (nil: firmware too old to say).
    /// Read once when tablet mode starts; a device change ends tablet mode first.
    var hostUsesTouchpad: () -> Bool? = { nil }
    /// The device has Android's input stack: touchpad scrolling works and the Android
    /// pointer and wheel curves apply. False for devices that ignore the touchpad (iOS).
    private var androidHost = true
    private var touchDown = false
    private var touchCenter = (x: 4000.0, y: 4000.0)
    private var touchDownAt = 0.0
    private var touchMoved = 0.0
    private var touchGeneration = 0
    private static let touchMid = 4000.0, touchMin = 900.0, touchMax = 7100.0, fingerGap = 600.0
    /// Half the distance between the two fingers; scrolling keeps it at fingerGap, pinching changes it.
    private var touchGap = fingerGap
    private static let pinchGapMin = 250.0, pinchGapMax = 3000.0
    private var cursorHidden = false
    /// Where the Mac cursor was parked when tablet mode started.
    private var parkedAt = CGPoint.zero
    private var lastReassert = 0.0
    private var parkFixes = 0             // per tablet-mode session

    init(link: SerialLink) { self.link = link }

    var isRunning: Bool { tap != nil }

    /// Installs the event tap. Fails without the Accessibility permission.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let types: [UInt32] = [
            CGEventType.keyDown.rawValue, CGEventType.keyUp.rawValue, CGEventType.flagsChanged.rawValue,
            CGEventType.mouseMoved.rawValue,
            CGEventType.leftMouseDown.rawValue, CGEventType.leftMouseUp.rawValue, CGEventType.leftMouseDragged.rawValue,
            CGEventType.rightMouseDown.rawValue, CGEventType.rightMouseUp.rawValue, CGEventType.rightMouseDragged.rawValue,
            CGEventType.otherMouseDown.rawValue, CGEventType.otherMouseUp.rawValue, CGEventType.otherMouseDragged.rawValue,
            CGEventType.scrollWheel.rawValue,
            14, // NSSystemDefined (media keys)
            29, 30, // NSEventTypeGesture, NSEventTypeMagnify (trackpad pinch)
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1)) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            let me = Unmanaged<InputCapture>.fromOpaque(refcon!).takeUnretainedValue()
            return me.handle(type: type, event: event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: mask,
                                        callback: callback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        tap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        source = src
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            let rl = CFRunLoopGetCurrent()
            CFRunLoopAddSource(rl, src, .commonModes)
            self?.tapRunLoop = rl
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "cursorbridge.eventtap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    func stop() {
        guard let t = tap else { return }
        let done = DispatchSemaphore(value: 0)
        perform { [self] in
            exitTabletMode()
            CGEvent.tapEnable(tap: t, enable: false)
            if let s = source, let rl = tapRunLoop { CFRunLoopRemoveSource(rl, s, .commonModes) }
            CFMachPortInvalidate(t)
            if let rl = tapRunLoop { CFRunLoopStop(rl) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1)
        tap = nil
        source = nil
        tapRunLoop = nil
    }

    /// Runs a block on the event-tap thread (where all capture state lives).
    func perform(_ block: @escaping () -> Void) {
        guard let rl = tapRunLoop else { block(); return }
        CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue, block)
        CFRunLoopWakeUp(rl)
    }

    /// Leaves tablet mode from any thread.
    func requestExit() { perform { [weak self] in self?.exitTabletMode() } }

    private func enterTabletMode() {
        guard !tabletMode, tap != nil else { return }
        resetState()
        let caps = hostUsesTouchpad()
        androidHost = caps ?? true
        tabletMode = true
        parkedAt = CGEvent(source: nil)?.location ?? .zero
        parkFixes = 0
        var display: CGDirectDisplayID = 0, count: UInt32 = 0
        if CGGetDisplaysWithPoint(parkedAt, 1, &display, &count) != .success || count == 0 {
            display = CGMainDisplayID()
        }
        macScreenWidth = max(CGDisplayBounds(display).width, 1)
        linIOS = IOSPointerLinearizer()
        CGAssociateMouseAndMouseCursorPosition(0)
        setCursorHidden(true)
        link.mouse(buttons: 0, dx: 0, dy: 0)   // wakes the tablet pointer
        appLog("tablet mode on, scroll=\(touchpadScroll && androidHost ? "touchpad" : "wheel") (host touchpad: \(caps.map { $0 ? "yes" : "no" } ?? "unknown"))")
        DispatchQueue.main.async { [weak self] in self?.onModeChange?(false) }
    }

    private func exitTabletMode() {
        guard tabletMode else { return }
        tabletMode = false
        link.releaseAll()
        resetState()
        CGAssociateMouseAndMouseCursorPosition(1)
        setCursorHidden(false)
        appLog("tablet mode off")
        DispatchQueue.main.async { [weak self] in self?.onModeChange?(false) }
    }

    private func resetState() {
        if touchDown { liftFingers() }
        mods = 0; keys = []; buttons = 0; rcmdPending = false
        fracX = 0; fracY = 0; scrollX = 0; scrollY = 0
    }

    // MARK: - Event handling

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return pass
        }

        if detectHotkey(type: type, event: event) {
            if tabletMode {
                exitTabletMode()
                return nil
            }
            if canEnter() { enterTabletMode() }
            else { DispatchQueue.main.async { [weak self] in self?.onModeChange?(true) } }
            return pass
        }

        guard tabletMode else { return pass }

        // Fail-safe: if the tablet link stopped answering, give input back to the Mac now.
        if !link.healthy {
            appLog("link not healthy, leaving tablet mode")
            exitTabletMode()
            return pass
        }

        switch type {
        case .keyDown:
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return nil } // tablet repeats itself
            if let usage = KeyMap.hid[event.getIntegerValueField(.keyboardEventKeycode)] {
                flushPendingRightCmd()
                if !keys.contains(usage) && keys.count < 6 { keys.append(usage) }
                sendKeyboard()
            }
            return nil

        case .keyUp:
            if let usage = KeyMap.hid[event.getIntegerValueField(.keyboardEventKeycode)] {
                keys.removeAll { $0 == usage }
                sendKeyboard()
            }
            return nil

        case .flagsChanged:
            handleFlags(event)
            return nil

        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            keepCursorParked()
            let scale = androidHost ? pointerScale : iosPointerScale
            var mx = event.getDoubleValueField(.mouseEventDeltaX) * scale
            var my = event.getDoubleValueField(.mouseEventDeltaY) * scale
            if linearizePointer && androidHost {
                let k = linPointer.adjust((mx * mx + my * my).squareRoot(), at: ProcessInfo.processInfo.systemUptime)
                let m = (mx * mx + my * my).squareRoot()
                if m > 0 { mx *= k / m; my *= k / m }
            } else if linearizePointer {
                let m = (mx * mx + my * my).squareRoot()
                if m > 0 {
                    let c = linIOS.counts(forPercent: m / macScreenWidth * 100,
                                          at: ProcessInfo.processInfo.systemUptime)
                    mx *= c / m; my *= c / m
                }
            }
            fracX += mx
            fracY += my
            let dx = Int(fracX.rounded(.towardZero)), dy = Int(fracY.rounded(.towardZero))
            fracX -= Double(dx); fracY -= Double(dy)
            if dx != 0 || dy != 0 { link.mouse(buttons: buttons, dx: dx, dy: dy) }
            return nil

        case .leftMouseDown, .rightMouseDown, .otherMouseDown,
             .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let bit: UInt8
            switch type {
            case .leftMouseDown, .leftMouseUp: bit = 0x01
            case .rightMouseDown, .rightMouseUp: bit = 0x02
            default:
                let n = event.getIntegerValueField(.mouseEventButtonNumber)
                bit = n == 2 ? 0x04 : n == 3 ? 0x08 : 0x10
            }
            let down = type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
            if down { flushPendingRightCmd(); buttons |= bit } else { buttons &= ~bit }
            link.mouse(buttons: buttons, dx: 0, dy: 0)
            return nil

        case .scrollWheel:
            handleScroll(event)
            return nil

        default:
            if type.rawValue == 14 { return handleSystemDefined(event) ? nil : pass }
            if type.rawValue == 29 || type.rawValue == 30 { return handlePinch(event) ? nil : pass }
            return nil
        }
    }

    /// Returns true when this event completes a right-Cmd double tap.
    private func detectHotkey(type: CGEventType, event: CGEvent) -> Bool {
        let now = Date()
        switch type {
        case .flagsChanged:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard code == Self.rightCmdKeycode else {
                if rcmdDownAt != nil { rcmdUsedInCombo = true }
                lastRcmdTap = .distantPast
                return false
            }
            let down = event.flags.rawValue & 0x10 != 0   // NX_DEVICERCMDKEYMASK
            if down {
                rcmdDownAt = now
                rcmdUsedInCombo = false
                return false
            }
            let wasTap = !rcmdUsedInCombo && (rcmdDownAt.map { now.timeIntervalSince($0) < Self.tapMaxHold } ?? false)
            rcmdDownAt = nil
            guard wasTap else { lastRcmdTap = .distantPast; return false }
            if now.timeIntervalSince(lastRcmdTap) < Self.doubleTapWindow {
                lastRcmdTap = .distantPast
                return true
            }
            lastRcmdTap = now
            return false
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            if rcmdDownAt != nil { rcmdUsedInCombo = true }
            lastRcmdTap = .distantPast
            return false
        default:
            return false
        }
    }

    private func handleFlags(_ event: CGEvent) {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if code == 0x39 {   // Caps Lock: macOS only reports the toggle, so send a press+release
            flushPendingRightCmd()
            keys.append(0x39); sendKeyboard()
            keys.removeAll { $0 == 0x39 }; sendKeyboard()
            return
        }
        if code == 0x3F { return }   // fn is consumed by macOS (it remaps arrows etc.)

        var target = KeyMap.modifiers(fromDeviceFlags: event.flags.rawValue)
        if target & KeyMap.rGui != 0 {
            // Hold back right Cmd until it is used with another key, so that the
            // hotkey taps never reach the tablet.
            if mods & KeyMap.rGui == 0 { rcmdPending = true; target &= ~KeyMap.rGui }
        } else {
            rcmdPending = false
        }
        if target != mods { mods = target; sendKeyboard() }
    }

    private func flushPendingRightCmd() {
        guard rcmdPending else { return }
        rcmdPending = false
        mods |= KeyMap.rGui
        sendKeyboard()
    }

    private func sendKeyboard() {
        link.keyboard(modifiers: mods, keys: keys)
    }

    // MARK: - Two-finger scroll as touchpad contacts

    private func sendFingers() {
        let c = touchCenter
        link.touch(mask: 0x03, [Int(c.x - touchGap), Int(c.y), Int(c.x + touchGap), Int(c.y)])
    }

    private func putFingersDown(gap: Double = InputCapture.fingerGap) {
        touchGeneration += 1
        touchCenter = (Self.touchMid, Self.touchMid)
        touchGap = gap
        touchDown = true
        touchDownAt = ProcessInfo.processInfo.systemUptime
        touchMoved = 0
        sendFingers()
    }

    private func liftFingers() {
        touchGeneration += 1
        touchDown = false
        let c = touchCenter
        link.touch(mask: 0, [Int(c.x - touchGap), Int(c.y), Int(c.x + touchGap), Int(c.y)])
    }

    /// Lifts the fingers, but never so soon after a tiny movement that the tablet
    /// would read it as a two-finger tap (right click).
    private func endTouchGesture() {
        guard touchDown else { return }
        let held = ProcessInfo.processInfo.systemUptime - touchDownAt
        let minHold = 0.3
        if held >= minHold || touchMoved > 160 { liftFingers(); return }
        let gen = touchGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + (minHold - held)) { [weak self] in
            self?.perform { [weak self] in
                guard let self, self.touchDown, self.touchGeneration == gen else { return }
                self.liftFingers()
            }
        }
    }

    /// Returns true if the event was handled as a touchpad gesture.
    private func handleTouchScroll(_ event: CGEvent) -> Bool {
        guard touchpadScroll, androidHost, event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 else { return false }
        let phase = event.getIntegerValueField(CGEventField(rawValue: 99)!)      // scroll phase
        let momentum = event.getIntegerValueField(CGEventField(rawValue: 123)!)  // momentum phase
        if momentum != 0 { return true }               // the tablet makes its own fling
        guard phase != 0 else { return false }         // not a trackpad gesture
        switch phase {
        case 1:                                         // began
            if !touchDown { putFingersDown() }
        case 2:                                         // changed
            if !touchDown { putFingersDown() }
            // Content follows the fingers (natural scrolling on the tablet).
            let dy = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) * touchUnitsPerPoint * scrollSpeed
            let dx = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2) * touchUnitsPerPoint * scrollSpeed
            var nx = touchCenter.x + dx, ny = touchCenter.y + dy
            if nx - touchGap < Self.touchMin || nx + touchGap > Self.touchMax
                || ny < Self.touchMin || ny > Self.touchMax {
                // Ran out of pad: lift and put the fingers back in the middle.
                liftFingers()
                putFingersDown()
                nx = touchCenter.x + dx; ny = touchCenter.y + dy
            }
            touchMoved += abs(dx) + abs(dy)
            touchCenter = (nx, ny)
            sendFingers()
        case 4, 8:                                      // ended, cancelled
            endTouchGesture()
        default:                                        // may-begin: fingers resting, nothing to do
            break
        }
        return true
    }

    /// Trackpad pinch as two touchpad fingers moving apart or together. Returns true
    /// when the event was a pinch and was handled; other gestures pass to the Mac.
    private func handlePinch(_ event: CGEvent) -> Bool {
        guard let ns = NSEvent(cgEvent: event), ns.type == .magnify else { return false }
        guard touchpadScroll, androidHost else { return true }   // no touchpad: drop it
        switch ns.phase {
        case .began:
            if touchDown { liftFingers() }      // a scroll still resting on the pad
            putFingersDown()
            appLog("pinch began")
        case .changed:
            if !touchDown { putFingersDown() }
            var gap = touchGap * (1 + ns.magnification)
            if gap > Self.pinchGapMax || gap < Self.pinchGapMin {
                // Out of room: lift and start again from the other end of the range.
                let restart = gap > Self.pinchGapMax ? Self.pinchGapMin : Self.pinchGapMax
                liftFingers()
                putFingersDown(gap: restart)
                gap = restart
            }
            touchMoved += abs(gap - touchGap) * 2
            touchGap = gap
            sendFingers()
        case .ended, .cancelled:
            endTouchGesture()
        default:
            break
        }
        return true
    }

    private func handleScroll(_ event: CGEvent) {
        if handleTouchScroll(event) { return }
        // Desired scroll in notches for this event.
        var ny: Double, nx: Double
        if event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 {
            // Trackpad / Magic Mouse: point deltas (momentum included, so flicks coast like on the Mac).
            ny = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) / pointsPerNotch
            nx = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2) / pointsPerNotch
        } else {
            ny = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
            nx = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
        }
        ny *= scrollSpeed; nx *= scrollSpeed
        if !androidHost && iosInvertScroll { ny = -ny; nx = -nx }
        if linearizeScroll && androidHost {
            let t = ProcessInfo.processInfo.systemUptime
            ny = linY.adjust(ny, at: t)
            nx = linX.adjust(nx, at: t)
        }
        // Accumulate in wheel units (1/wheelSubdivisions of a notch).
        let subdiv = androidHost ? wheelSubdivisions : iosWheelSubdivisions
        scrollY += ny * subdiv
        scrollX += nx * subdiv
        var wy = Int(scrollY.rounded(.towardZero))
        var wx = Int(scrollX.rounded(.towardZero))
        scrollY -= Double(wy)
        scrollX -= Double(wx)
        // macOS: +axis1 = content moves down (scroll up) = HID wheel +.
        // macOS: +axis2 = content moves right (scroll left) = HID pan -.
        while wy != 0 || wx != 0 {
            let y = max(-127, min(127, wy)), x = max(-127, min(127, wx))
            link.mouse(buttons: buttons, dx: 0, dy: 0, wheel: y, pan: -x)
            wy -= y; wx -= x
        }
    }

    /// Media keys (volume, brightness, play). Returns true if consumed.
    private func handleSystemDefined(_ event: CGEvent) -> Bool {
        guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return false }
        let data1 = ns.data1
        let keyCode = (data1 & 0xFFFF_0000) >> 16
        let state = (data1 & 0xFF00) >> 8
        guard let usage = KeyMap.consumer[keyCode] else { return true }
        if state == 0x0A { link.consumer(usage: usage) }        // key down
        else if state == 0x0B { link.consumer(usage: 0) }       // key up
        return true
    }

    // MARK: - Cursor

    /// The window server sometimes drops the cursor detach or the hide (seen rarely:
    /// the Mac cursor followed the trackpad while input still went to the tablet).
    /// A few times a second, read the real cursor position; if it left the spot where
    /// it was parked, detach, hide and park it again. The event's own location is not
    /// usable for this: while detached it still advances with the motion.
    private func keepCursorParked() {
        // A real escape is rare. If it keeps firing, the check itself is wrong on this
        // system; stop, because each warp briefly pauses mouse input.
        guard parkFixes < 3 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastReassert > 0.25 else { return }
        lastReassert = now
        guard let p = CGEvent(source: nil)?.location,
              abs(p.x - parkedAt.x) > 2 || abs(p.y - parkedAt.y) > 2 else { return }
        parkFixes += 1
        CGAssociateMouseAndMouseCursorPosition(0)
        CGWarpMouseCursorPosition(parkedAt)
        // Show then hide keeps this app's hide count at one, so leaving tablet mode
        // still shows the cursor.
        Self.allowBackgroundCursorChanges()
        CGDisplayShowCursor(CGMainDisplayID())
        CGDisplayHideCursor(CGMainDisplayID())
        appLog("cursor escaped while in tablet mode (moved to \(Int(p.x)),\(Int(p.y)) from \(Int(parkedAt.x)),\(Int(parkedAt.y))); parked and hidden again")
    }

    private func setCursorHidden(_ hidden: Bool) {
        guard hidden != cursorHidden else { return }
        if hidden {
            Self.allowBackgroundCursorChanges()
            CGDisplayHideCursor(CGMainDisplayID())
        } else {
            CGDisplayShowCursor(CGMainDisplayID())
        }
        cursorHidden = hidden
    }

    /// A background (menu bar) app may only hide the cursor after setting this
    /// window-server connection property.
    private static func allowBackgroundCursorChanges() {
        typealias DefaultConn = @convention(c) () -> Int32
        typealias SetProp = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let h = dlopen(nil, RTLD_NOW)
        guard let c = dlsym(h, "_CGSDefaultConnection"), let s = dlsym(h, "CGSSetConnectionProperty") else { return }
        let conn = unsafeBitCast(c, to: DefaultConn.self)()
        _ = unsafeBitCast(s, to: SetProp.self)(conn, conn, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}

/// iOS accelerates the pointer and has no setting to turn that off. Measured on an
/// iPhone at the default tracking speed (moves of fixed length at fixed count rates,
/// stop position read off the screen): percent of screen width per count, by count
/// rate. Given the wanted speed in percent of screen width per second, this sends the
/// count rate that iOS turns into exactly that speed.
struct IOSPointerLinearizer {
    static let gainTable: [(rate: Double, gain: Double)] = [
        (0, 0.1667), (300, 0.1667), (800, 0.30), (2000, 0.583), (4000, 0.625),
    ]
    private var rate = 0.0      // smoothed wanted percent per second
    private var last = 0.0

    static func gain(at v: Double) -> Double {
        let t = gainTable
        guard v < t[t.count - 1].rate else { return t[t.count - 1].gain }
        var i = 1
        while v > t[i].rate { i += 1 }
        let a = t[i - 1], b = t[i]
        return a.gain + (b.gain - a.gain) * (v - a.rate) / (b.rate - a.rate)
    }

    /// Count rate whose iOS output is `percentPerSecond` (output = rate * gain(rate),
    /// which rises with rate, so bisection finds it).
    static func countRate(for percentPerSecond: Double) -> Double {
        let top = gainTable[gainTable.count - 1]
        if percentPerSecond >= top.rate * top.gain { return percentPerSecond / top.gain }
        var lo = 0.0, hi = top.rate
        for _ in 0..<30 {
            let mid = (lo + hi) / 2
            if mid * gain(at: mid) < percentPerSecond { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    mutating func counts(forPercent p: Double, at t: Double) -> Double {
        let dt = t - last
        last = t
        if dt <= 0 || dt > 0.12 {
            rate = 0                                    // a new movement
        } else {
            let instant = p / max(dt, 0.004)
            rate += (instant - rate) * min(1, dt / 0.05)  // ~50 ms smoothing
        }
        guard rate > 0 else { return p / Self.gainTable[0].gain }
        return p * Self.countRate(for: rate) / rate
    }
}

/// Android multiplies wheel motion by a speed-dependent factor (VelocityControl:
/// x1 up to 15 notches/s, rising linearly to x4 at 50 notches/s). Two-finger
/// trackpad scrolling easily exceeds that, which makes the tablet jump. This sends
/// fewer notches when fast, so that after Android's boost the speed matches the Mac.
struct WheelLinearizer {
    var low = 15.0, high = 50.0, accel = 4.0

    init(low: Double = 15, high: Double = 50, accel: Double = 4) {
        self.low = low; self.high = high; self.accel = accel
    }
    private var rate = 0.0      // smoothed desired notches per second
    private var last = 0.0

    mutating func adjust(_ notches: Double, at t: Double) -> Double {
        let dt = t - last
        last = t
        if dt <= 0 || dt > 0.12 {
            rate = 0                                    // a new gesture
        } else {
            let instant = abs(notches) / max(dt, 0.004)
            rate += (instant - rate) * min(1, dt / 0.05)  // ~50 ms smoothing
        }
        let vd = rate
        guard vd > low else { return notches }
        // Solve vo * f(vo) = vd, f(v) = 1 + (v - low) / (high - low) * (accel - 1)
        let k = (accel - 1) / (high - low)
        let vo: Double
        if vd >= high * accel {
            vo = vd / accel
        } else {
            let b = 1 - k * low
            vo = (-b + (b * b + 4 * k * vd).squareRoot()) / (2 * k)
        }
        return notches * vo / vd
    }
}
