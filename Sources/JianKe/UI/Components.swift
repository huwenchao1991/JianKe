import SwiftUI

enum Ink {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let n = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
                return NSColor(
                    srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
                    blue: CGFloat(n & 255) / 255, alpha: 1)
            })
    }
    static let paper = adaptive(0xFAFBF9, 0x1B2122)
    static let field = adaptive(0xFFFFFF, 0x293132)
    static let text = adaptive(0x182E2E, 0xF3F6F5)
    static let muted = adaptive(0x637473, 0xAABDBC)
    static let brand = adaptive(0x106E60, 0x8BDAC1)
    static let light = adaptive(0xE5F2EB, 0x244039)
    static let line = adaptive(0xDCE5DF, 0x364444)
    static let mint = Color(red: 0.79, green: 0.96, blue: 0.81)
    static let gold = Color(red: 1, green: 0.75, blue: 0.46)
    static let deep = Color(red: 0.047, green: 0.239, blue: 0.233)
}
func focusClock(_ seconds: Double) -> String {
    let t = Int(max(0, seconds + 0.000001))
    let mmss = String(format: "%02d:%02d", t / 60 % 60, t % 60)
    return t < 3600 ? mmss : "\(t/3600):" + mmss
}
func durationLabel(_ seconds: Double) -> String {
    let total = Int(max(0, seconds).rounded(.down))
    if total == 0 && seconds > 0 { return "不足 1 秒" }
    if total < 60 { return total == 0 ? "0 分钟" : "\(total) 秒" }
    if total < 3600 { return "\(total/60) 分钟" }
    return total % 3600 < 60 ? "\(total/3600) 小时" : "\(total/3600) 小时 \(total/60%60) 分"
}
struct Glyph: View {
    let icon: String
    let label: String
    let tap: () -> Void
    @LocalState private var hover = false
    init(_ icon: String, _ label: String, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.tap = action
    }
    var body: some View {
        Button(action: tap) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28).contentShape(Rectangle())
                .foregroundStyle(hover ? Ink.brand : Ink.muted)
                .background(hover ? Ink.light : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.onHover { hover = $0 }.help(label).accessibilityLabel(label)
    }
}

struct WindowGrip: NSViewRepresentable {
    final class Area: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            NSCursor.closedHand.push()
            defer { NSCursor.pop() }
            window.performDrag(with: event)
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> Area {
        let v = Area()
        v.toolTip = "按住拖动窗口"
        return v
    }
    func updateNSView(_ view: Area, context: Context) {}
}

typealias LocalState<T> = SwiftUI.State<T>
