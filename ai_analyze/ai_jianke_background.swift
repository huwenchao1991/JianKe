import AppKit

// Coordinates match the Finder icon view in ai_package_jianke.py.
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let canvas = NSRect(x: 0, y: 0, width: 660, height: 390)
func color(_ rgb: Int) -> NSColor {
    NSColor(
        srgbRed: CGFloat((rgb >> 16) & 255) / 255,
        green: CGFloat((rgb >> 8) & 255) / 255,
        blue: CGFloat(rgb & 255) / 255, alpha: 1)
}
func label(_ string: String, top: CGFloat, size: CGFloat, weight: NSFont.Weight, ink: Int) {
    let text = NSAttributedString(
        string: string,
        attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color(ink),
        ])
    let box = text.size()
    text.draw(at: NSPoint(x: round(canvas.midX - box.width / 2), y: round(canvas.height - top - box.height)))
}

for scale in 1...2 {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 660 * scale, pixelsHigh: 390 * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    NSGradient(starting: color(0xE4F5EE), ending: color(0xFAFCFB))!.draw(in: canvas, angle: -90)
    label("安装简刻", top: 35, size: 27, weight: .semibold, ink: 0x103F39)
    label("将左侧的简刻拖到右侧的“应用程序”文件夹", top: 82, size: 15, weight: .regular, ink: 0x3B635D)
    let y = canvas.height - 202
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 297, y: y))
    arrow.line(to: NSPoint(x: 375, y: y))
    arrow.move(to: NSPoint(x: 357, y: y + 18))
    arrow.line(to: NSPoint(x: 375, y: y))
    arrow.line(to: NSPoint(x: 357, y: y - 18))
    arrow.lineWidth = 5.5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    color(0x197761).setStroke()
    arrow.stroke()
    for (i, rgb) in [0xA7D6C7, 0x56AA90].enumerated() {
        color(rgb).setFill()
        NSBezierPath(ovalIn: NSRect(x: CGFloat(270 + i * 12), y: y - 3, width: 6, height: 6)).fill()
    }
    color(0xD7E9E2).setFill()
    NSRect(x: 62, y: 74, width: 536, height: 1).fill()
    label("也可以双击“简刻”，按提示安装", top: 337, size: 14, weight: .regular, ink: 0x52716C)
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 2 ? "@2x" : ""
    try rep.representation(using: .png, properties: [:])!
        .write(to: output.appendingPathComponent("installer" + suffix + ".png"))
}
