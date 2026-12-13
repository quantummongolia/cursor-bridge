// Renders the app icon: a plain triangular pointer, white on a black rounded square.
//   swift make_icon.swift && iconutil -c icns AppIcon.iconset -o AppIcon.icns && rm -r AppIcon.iconset
import AppKit


func render(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.shouldAntialias = true
    let s = CGFloat(size) / 1024
    // macOS icon grid: 824 px body with a 185 px corner radius, centred.
    let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    NSColor(white: 0.06, alpha: 1).setFill()
    NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s).fill()
    // Arrowhead pointing up-left, symmetric about the diagonal, with a shallow
    // notch in its base so it reads as a pointer rather than a play button.
    // Corners are rounded by stroking the same path with a round join.
    func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * s, y: (1024 - y) * s) }
    let tri = NSBezierPath()
    tri.move(to: p(316, 296))      // tip
    tri.line(to: p(446, 724))
    tri.line(to: p(546, 546))      // notch
    tri.line(to: p(724, 446))
    tri.close()
    tri.lineJoinStyle = .round
    tri.lineWidth = 56 * s
    NSColor.white.set()
    tri.fill()
    tri.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = URL(fileURLWithPath: "AppIcon.iconset")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: dir.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: dir.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
