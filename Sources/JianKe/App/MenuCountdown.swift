import AppKit
import Combine

// Both the status item and the open panel render this same whole-second snapshot.
struct CountdownReading: Equatable {
    let phase: Phase?
    let running: Bool
    let seconds: Int
    let duration: Int

    init(session: Session?, remaining: Double) {
        phase = session?.phase
        running = session?.running == true
        seconds = Int(ceil(max(0, remaining)))
        duration = max(1, Int(ceil(session?.length ?? remaining)))
    }

    var text: String { String(format: "%02d:%02d", seconds / 60, seconds % 60) }
    var counting: Bool { phase?.ticking == true }
    var progress: Double {
        guard counting else { return 1 }
        return max(0, 1 - Double(seconds) / Double(duration))
    }
    var statusTitle: String { counting ? text : "" }
    var description: String {
        let state: String
        switch phase {
        case .focus: state = running ? "正在专注" : "专注已暂停"
        case .rest: state = running ? "正在休息" : "休息已暂停"
        case .ready: state = "专注完成，该休息了"
        case .rested: state = "休息结束"
        case nil: state = "待办与专注"
        }
        return "简刻 · " + state + (counting ? " · 剩余 " + text : "")
    }

    // Recalculate the next boundary after every wake-up, including partial seconds
    // after a pause. The independent end alarm handles the last second.
    static func nextRefresh(afterRemaining remaining: Double) -> TimeInterval? {
        guard remaining > 1 else { return nil }
        return max(0.01, remaining - (ceil(remaining) - 1))
    }
}

// A separate observable keeps a changing second from rebuilding the task list.
@MainActor
final class CountdownDisplay: ObservableObject {
    @Published private(set) var reading = CountdownReading(session: nil, remaining: 0)

    func update(session: Session?, remaining: Double) {
        let next = CountdownReading(session: session, remaining: remaining)
        if next != reading { reading = next }
    }
}

@MainActor
final class MenuIndicator {
    private let item: NSStatusItem
    private var timer: Timer?
    var refreshing: Bool { timer?.isValid == true }

    init(item: NSStatusItem) { self.item = item }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // Only the presentation wakes once per displayed second. The alarm and
    // persistence use the journal's independent monotonic clock and transitions.
    func update(_ model: Journal) {
        stop()
        let remaining = model.refreshCountdown()
        let reading = model.countdown.reading
        Self.apply(reading, to: item)
        guard reading.running, let delay = CountdownReading.nextRefresh(afterRemaining: remaining) else {
            return
        }
        let next = Timer(fire: Date(timeIntervalSinceNow: delay), interval: 0, repeats: false) {
            [weak self, weak model] fired in
            MainActor.assumeIsolated {
                guard let self, self.timer === fired, let model else { return }
                self.update(model)
            }
        }
        next.tolerance = 0.035
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    static func progressRing(_ fraction: Double, paused: Bool) -> NSImage {
        // The transparent trailing margin leaves five points between ring and time.
        let image = NSImage(size: NSSize(width: 21, height: 18), flipped: false) { _ in
            let bounds = NSRect(x: 0, y: 0, width: 18, height: 18)
            let center = NSPoint(x: bounds.midX, y: bounds.midY)
            let radius: CGFloat = 8
            let track = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            track.lineWidth = 2
            NSColor.black.withAlphaComponent(0.28).setStroke()
            track.stroke()
            if fraction > 0 {
                let arc = NSBezierPath()
                arc.appendArc(
                    withCenter: center, radius: radius, startAngle: 90,
                    endAngle: 90 - 360 * min(fraction, 1), clockwise: true)
                arc.lineWidth = 2
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }
            if paused {
                NSColor.black.setFill()
                for x in [6.0, 10.0] {
                    NSBezierPath(
                        roundedRect: NSRect(x: x, y: 5.5, width: 2, height: 7), xRadius: 0.7, yRadius: 0.7
                    ).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    static func apply(_ reading: CountdownReading, to item: NSStatusItem) {
        guard let button = item.button else { return }
        if reading.counting {
            if button.title.isEmpty {
                button.imagePosition = .imageLeading
                button.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
                item.length = NSStatusItem.variableLength
            }
            button.title = reading.statusTitle
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
            item.length = NSStatusItem.squareLength
        }
        let image: NSImage?
        switch reading.phase {
        case .focus:
            image = progressRing(reading.progress, paused: !reading.running)
        case .rest:
            image = NSImage(
                systemSymbolName: reading.running ? "cup.and.saucer" : "pause.circle",
                accessibilityDescription: nil)
        case .ready, .rested:
            image = NSImage(systemSymbolName: "bell.badge.fill", accessibilityDescription: nil)
        case nil:
            image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)
        }
        image?.isTemplate = true
        button.image = image
        button.toolTip = reading.description
        button.setAccessibilityLabel(reading.description)
    }
}
