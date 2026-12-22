import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let n = pt * scale
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
        let base = NSBezierPath(
            roundedRect: NSRect(x: 76, y: 76, width: 872, height: 872), xRadius: 204, yRadius: 204)
        let start = NSColor(srgbRed: 0.08, green: 0.44, blue: 0.39, alpha: 1)
        let end = NSColor(srgbRed: 0.025, green: 0.22, blue: 0.225, alpha: 1)
        NSGradient(starting: start, ending: end)!.draw(in: base, angle: -60)
        let circle = NSBezierPath()
        circle.appendArc(
            withCenter: NSPoint(x: 512, y: 512), radius: 271, startAngle: 92, endAngle: 392, clockwise: false)
        circle.lineCapStyle = .round
        circle.lineWidth = 76
        NSColor(srgbRed: 0.83, green: 0.99, blue: 0.82, alpha: 1).setStroke()
        circle.stroke()
        let check = NSBezierPath()
        check.move(to: NSPoint(x: 386, y: 510))
        check.line(to: NSPoint(x: 487, y: 412))
        check.line(to: NSPoint(x: 654, y: 606))
        check.lineWidth = 75
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        NSColor.white.setStroke()
        check.stroke()
        NSColor(srgbRed: 1, green: 0.69, blue: 0.39, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 590, y: 697, width: 111, height: 111)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try rep.representation(using: .png, properties: [:])!.write(
            to: root.appendingPathComponent("icon_\(pt)x\(pt)\(suffix).png"))
    }
}
