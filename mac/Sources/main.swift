import AppKit
import ApplicationServices
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let link = SerialLink()
    private lazy var capture = InputCapture(link: link)
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var lastTrusted: Bool?

    private var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "enabled") }
    }

    /// Tuning without a menu: `defaults write local.cursorbridge pointerScale -float 0.4`
    private func applySettings() {
        let d = UserDefaults.standard
        capture.pointerScale = d.object(forKey: "pointerScale") as? Double ?? 1.0
        capture.iosPointerScale = d.object(forKey: "iosPointerScale") as? Double ?? 2.5
        capture.iosWheelSubdivisions = d.object(forKey: "iosWheelSubdivisions") as? Double ?? 1
        capture.iosInvertScroll = d.object(forKey: "iosInvertScroll") as? Bool ?? true
        capture.linearizePointer = d.object(forKey: "linearizePointer") as? Bool ?? true
        capture.touchpadScroll = d.object(forKey: "touchpadScroll") as? Bool ?? true
        capture.touchUnitsPerPoint = d.object(forKey: "touchUnitsPerPoint") as? Double ?? 4.0
        capture.scrollSpeed = d.object(forKey: "scrollSpeed") as? Double ?? 1.0
        capture.wheelSubdivisions = d.object(forKey: "wheelSubdivisions") as? Double ?? 16
        capture.pointsPerNotch = d.object(forKey: "pointsPerNotch") as? Double ?? 40
        capture.linearizeScroll = d.object(forKey: "linearizeScroll") as? Bool ?? true
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        applySettings()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // Click: on/off. Right-click: Quit.
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        // Start at login (shows once in System Settings > General > Login Items).
        if SMAppService.mainApp.status != .enabled {
            do { try SMAppService.mainApp.register() } catch { appLog("login item: \(error)") }
        }

        link.onChange = { [weak self] in self?.linkChanged() }
        let link = self.link
        capture.hostUsesTouchpad = { link.hostUsesTouchpad }
        capture.canEnter = { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true ? link.healthy : false }
        capture.onModeChange = { [weak self] refused in
            if refused { NSSound.beep() }
            self?.updateIcon()
        }

        // Ask for Accessibility once; the tap is (re)tried on every tick.
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(leaveTabletMode), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(leaveTabletMode), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(leaveTabletMode),
                                                            name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)

        appLog("launch, trusted=\(AXIsProcessTrusted())")
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    func applicationWillTerminate(_ note: Notification) {
        capture.stop()
        link.close()
    }

    private func tick() {
        link.tick()
        if capture.tabletMode && !link.healthy { capture.requestExit() }
        let trusted = AXIsProcessTrusted()
        if trusted != lastTrusted { appLog("trusted=\(trusted)"); lastTrusted = trusted }
        if enabled && !capture.isRunning && trusted { appLog("event tap start: \(capture.start())") }
        updateIcon()
    }

    private func linkChanged() {
        appLog("link open=\(link.isOpen) tablet=\(link.tabletConnected)")
        if capture.tabletMode && !link.healthy {
            capture.requestExit()
            NSSound.beep()
        }
        updateIcon()
    }

    @objc private func leaveTabletMode() {
        capture.requestExit()
    }

    private func updateIcon() {
        let img: NSImage?
        if !enabled { img = Self.slashed(Self.symbol("keyboard")) }        // off: keyboard crossed out
        else if capture.tabletMode { img = Self.symbol("ipad.landscape") }
        else if link.isOpen && link.tabletConnected && AXIsProcessTrusted() { img = Self.symbol("keyboard") }
        else { img = Self.symbol("keyboard.badge.ellipsis") }        // waiting: no board, no device, or no permission
        img?.isTemplate = true
        statusItem.button?.image = img
    }

    private static func symbol(_ name: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: "Cursor Bridge")
            ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Cursor Bridge")!
    }

    /// The image with a diagonal line through it (SF Symbols has no keyboard.slash).
    private static func slashed(_ base: NSImage) -> NSImage {
        let s = base.size
        let size = NSSize(width: s.width, height: s.height + 2)
        return NSImage(size: size, flipped: false) { rect in
            base.draw(in: NSRect(x: 0, y: 1, width: s.width, height: s.height))
            // A ~45 degree line as tall as the glyph, centred, like the AirDrop-off icon.
            let side = rect.height - 1
            let x0 = (rect.width - side) / 2
            let line = NSBezierPath()
            line.move(to: NSPoint(x: x0, y: rect.maxY - 0.5))
            line.line(to: NSPoint(x: x0 + side, y: rect.minY + 0.5))
            line.lineCapStyle = .round
            // Clear a thin gap around the line so it reads clearly, then draw it.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            line.lineWidth = 3.2
            line.stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setStroke()
            line.lineWidth = 1.3
            line.stroke()
            return true
        }
    }

    // MARK: - Status item

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            let q = NSMenuItem(title: "Гарах", action: #selector(quit), keyEquivalent: "")
            q.target = self
            menu.addItem(q)
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
            return
        }
        if !AXIsProcessTrusted() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            return
        }
        enabled.toggle()
        if enabled { capture.start() } else { capture.stop() }   // off = no event tap at all
        appLog("enabled=\(enabled)")
        updateIcon()
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
