// Draws the app icon: a road between three coloured lanes of network nodes.
import AppKit
let out = CommandLine.arguments[1]
func draw(_ px: Int) -> Data {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.15, blue: 0.24, alpha: 1), ending: NSColor(srgbRed: 0.20, green: 0.32, blue: 0.46, alpha: 1))!.draw(in: plate, angle: 90)
    plate.addClip()
    let road = NSBezierPath(); road.move(to: NSPoint(x: 180, y: 100)); road.line(to: NSPoint(x: 460, y: 640)); road.line(to: NSPoint(x: 564, y: 640)); road.line(to: NSPoint(x: 844, y: 100)); road.close()
    NSColor(white: 0.09, alpha: 1).setFill(); road.fill()
    let ends: [(CGFloat, CGFloat, NSColor)] = [(300, 780, NSColor(srgbRed: 0.2, green: 0.55, blue: 0.93, alpha: 1)), (512, 820, NSColor(srgbRed: 0.95, green: 0.45, blue: 0.19, alpha: 1)), (724, 780, NSColor(srgbRed: 0, green: 0.74, blue: 0.6, alpha: 1))]
    for (x, y, c) in ends {
        let p = NSBezierPath(); p.move(to: NSPoint(x: 512, y: 330)); p.line(to: NSPoint(x: x, y: y)); p.lineWidth = 26; c.setStroke(); p.stroke()
        c.setFill(); NSBezierPath(ovalIn: NSRect(x: x - 58, y: y - 58, width: 116, height: 116)).fill()
    }
    NSColor.white.setFill(); NSBezierPath(roundedRect: NSRect(x: 392, y: 250, width: 240, height: 120), xRadius: 40, yRadius: 40).fill(); NSBezierPath(roundedRect: NSRect(x: 432, y: 340, width: 160, height: 90), xRadius: 36, yRadius: 36).fill()
    NSColor(white: 0.09, alpha: 1).setFill(); for x: CGFloat in [420, 544] { NSBezierPath(roundedRect: NSRect(x: x, y: 220, width: 60, height: 56), xRadius: 16, yRadius: 16).fill() }
    return r.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] { for k in [1, 2] { try! draw(s * k).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png")) } }
