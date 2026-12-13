import Foundation
import IOKit
import IOKit.serial

/// USB serial link to the ESP32 "Cursor Bridge" firmware.
///
/// All file-descriptor work happens on a private serial queue, so a stuck or
/// vanished device can never block the input event tap or the main thread.
final class SerialLink {
    enum FrameType: UInt8 {
        case keyboard = 0x01, mouse = 0x02, consumer = 0x03, release = 0x04, touch = 0x05, ping = 0x10
    }
    private static let sync: UInt8 = 0xA5
    private static let statusType: UInt8 = 0x80
    static let usbProductName = "Cursor Bridge"
    /// The firmware answers every ping (sent each 0.5 s); older status means the link is not usable.
    private static let staleAfter: TimeInterval = 1.5

    /// Called on the main queue whenever open/connected state changes.
    var onChange: (() -> Void)?

    private let io = DispatchQueue(label: "cursorbridge.serial")
    private let lock = NSLock()
    private var _isOpen = false
    private var _tabletConnected = false
    private var _lastStatus: TimeInterval = 0
    private var _hostCaps: UInt8?          // nil until a status carries it (firmware 12+)
    private var pendingWrites = 0          // guarded by lock

    // io-queue only
    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var rx: [UInt8] = []
    private var openedAt: TimeInterval = 0

    var isOpen: Bool { lock.withLock { _isOpen } }
    var tabletConnected: Bool { lock.withLock { _tabletConnected } }
    /// Whether the connected device read the touchpad's feature reports, which a device
    /// with a touchpad driver does when it connects. nil when the firmware does not report it.
    var hostUsesTouchpad: Bool? { lock.withLock { _hostCaps.map { $0 & 0x03 != 0 } } }

    /// True when input sent now will reach the tablet. Safe from any thread.
    var healthy: Bool {
        lock.withLock {
            _isOpen && _tabletConnected && ProcessInfo.processInfo.systemUptime - _lastStatus < Self.staleAfter
        }
    }

    /// Finds the /dev/cu.* path of the USB device named "Cursor Bridge".
    static func findPort() -> String? {
        guard let match = IOServiceMatching(kIOSerialBSDServiceValue) else { return nil }
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }
        let opts = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        while true {
            let svc = IOIteratorNext(iter)
            if svc == 0 { break }
            defer { IOObjectRelease(svc) }
            let product = (IORegistryEntrySearchCFProperty(svc, kIOServicePlane, "USB Product Name" as CFString, kCFAllocatorDefault, opts)
                ?? IORegistryEntrySearchCFProperty(svc, kIOServicePlane, "kUSBProductString" as CFString, kCFAllocatorDefault, opts)) as? String
            if product == usbProductName,
               let path = IORegistryEntryCreateCFProperty(svc, kIOCalloutDeviceKey as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String {
                return path
            }
        }
        return nil
    }

    /// Called every 0.5 s from the main thread: connects, pings, and drops a dead link.
    func tick() {
        io.async { [self] in
            if fd < 0 {
                if let path = Self.findPort() { openPort(path) }
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            let last = lock.withLock { _lastStatus }
            if now - max(last, openedAt) > 3 { closePort(); return }
            writeFrame(.ping, [])
        }
    }

    func close() { io.sync { closePort() } }

    func send(_ type: FrameType, _ payload: [UInt8] = []) {
        // Never queue without bound: if the device stopped reading, drop.
        let ok: Bool = lock.withLock {
            guard _isOpen, pendingWrites < 64 else { return false }
            pendingWrites += 1
            return true
        }
        guard ok else { return }
        io.async { [self] in
            lock.withLock { pendingWrites = max(0, pendingWrites - 1) }
            writeFrame(type, payload)
        }
    }

    func keyboard(modifiers: UInt8, keys: [UInt8]) {
        var k = Array(keys.prefix(6))
        while k.count < 6 { k.append(0) }
        send(.keyboard, [modifiers, 0] + k)
    }

    func mouse(buttons: UInt8, dx: Int, dy: Int, wheel: Int = 0, pan: Int = 0) {
        func le16(_ v: Int) -> [UInt8] {
            let c = Int16(clamping: v)
            return [UInt8(truncatingIfNeeded: c), UInt8(truncatingIfNeeded: c >> 8)]
        }
        let w = Int8(clamping: wheel), p = Int8(clamping: pan)
        send(.mouse, [buttons] + le16(dx) + le16(dy) + [UInt8(bitPattern: w), UInt8(bitPattern: p)])
    }

    func consumer(usage: UInt16) {
        send(.consumer, [UInt8(usage & 0xFF), UInt8(usage >> 8)])
    }

    func releaseAll() { send(.release) }

    /// Two-finger touchpad state: mask bit0/bit1 = finger down, positions in touchpad units.
    func touch(mask: UInt8, _ xy: [Int]) {
        var payload: [UInt8] = [mask]
        for v in xy.prefix(4) {
            let c = UInt16(clamping: max(0, v))
            payload += [UInt8(c & 0xFF), UInt8(c >> 8)]
        }
        send(.touch, payload)
    }

    // MARK: - io queue

    private func openPort(_ path: String) {
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { return }
        var t = termios()
        tcgetattr(fd, &t)
        cfmakeraw(&t)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        t.c_cflag &= ~tcflag_t(HUPCL)
        cfsetspeed(&t, speed_t(B115200))
        tcsetattr(fd, TCSANOW, &t)

        self.fd = fd
        rx.removeAll()
        openedAt = ProcessInfo.processInfo.systemUptime
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: io)
        src.setEventHandler { [weak self] in self?.readAvailable() }
        src.setCancelHandler {
            tcflush(fd, TCIOFLUSH)          // discard unsent output so close() cannot wait on it
            Darwin.close(fd)
        }
        src.resume()
        readSource = src
        setState(open: true, connected: false)
        writeFrame(.ping, [])
    }

    private func closePort() {
        guard fd >= 0 else { return }
        readSource?.cancel()
        readSource = nil
        fd = -1
        setState(open: false, connected: false)
    }

    private func writeFrame(_ type: FrameType, _ payload: [UInt8]) {
        guard fd >= 0 else { return }
        var frame: [UInt8] = [Self.sync, type.rawValue, UInt8(payload.count)]
        frame += payload
        var x: UInt8 = 0
        for b in frame.dropFirst() { x ^= b }
        frame.append(x)
        let n = frame.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        if n < 0 && errno != EAGAIN { closePort() }   // EAGAIN: device busy, frame dropped
    }

    private func readAvailable() {
        guard fd >= 0 else { return }
        var buf = [UInt8](repeating: 0, count: 256)
        let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        if n == 0 || (n < 0 && errno != EAGAIN) { closePort(); return }
        guard n > 0 else { return }
        rx += buf.prefix(n)
        parse()
    }

    private func parse() {
        while true {
            guard let start = rx.firstIndex(of: Self.sync) else { rx.removeAll(); return }
            if start > 0 { rx.removeFirst(start) }
            guard rx.count >= 3 else { return }
            let len = Int(rx[2])
            guard rx.count >= 4 + len else { return }
            let frame = Array(rx[0..<(4 + len)])
            rx.removeFirst(4 + len)
            var x: UInt8 = 0
            for b in frame[1..<(3 + len)] { x ^= b }
            guard x == frame[3 + len] else { continue }
            if frame[1] == Self.statusType && len >= 1 {
                lock.withLock {
                    _lastStatus = ProcessInfo.processInfo.systemUptime
                    _hostCaps = len >= 8 ? frame[10] : nil
                }
                setState(open: true, connected: frame[3] != 0)
            }
        }
    }

    private func setState(open: Bool, connected: Bool) {
        let changed: Bool = lock.withLock {
            let c = _isOpen != open || _tabletConnected != connected
            _isOpen = open
            _tabletConnected = connected
            if !open { pendingWrites = 0; _hostCaps = nil }
            return c
        }
        if changed { DispatchQueue.main.async { [weak self] in self?.onChange?() } }
    }
}
