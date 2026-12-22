import AppKit
import SwiftUI

// The floating panel can accept a click without taking keyboard focus from another app.
private final class RestHost: NSHostingView<RestCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class RestPanel: NSPanel {
    static let cardSize = CGSize(width: 264, height: 146)
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.cardSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "简刻 · 休息倒计时"
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isMovable = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
    }

    static func origin(in area: CGRect) -> CGPoint {
        CGPoint(
            x: round(area.midX - cardSize.width / 2),
            y: round(max(area.minY, area.maxY - cardSize.height - 52)))
    }
}

@MainActor
final class RestPresenter {
    private(set) lazy var panel = RestPanel()
    private var shownID: String?

    // Show once per break. A pause, wake or resume must respect a user's dismissal.
    func sync(_ model: Journal) {
        guard let s = model.session, s.phase == .rest else {
            if shownID != nil {
                hide()
                shownID = nil
            }
            return
        }
        if s.running && shownID != s.id { show(model) }
    }

    func hide() {
        guard shownID != nil else { return }
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func show(_ model: Journal) {
        guard let s = model.session, s.phase == .rest else { return }
        let id = s.id
        shownID = id
        let card = RestCard(
            display: model.countdown,
            toggle: {
                guard let current = model.session, current.id == id, current.phase == .rest else { return }
                if current.running { model.pause() } else { model.resume() }
            },
            end: {
                guard model.session?.id == id, model.session?.phase == .rest else { return }
                model.stop()
            },
            dismiss: { [weak self] in
                guard self?.shownID == id else { return }
                self?.hide()
            })
        let host = RestHost(rootView: card)
        host.sizingOptions = []
        panel.contentView = host
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main {
            panel.setFrameOrigin(RestPanel.origin(in: screen.visibleFrame))
        }
        panel.orderFrontRegardless()
    }
}

struct RestCard: View {
    @ObservedObject var display: CountdownDisplay
    let toggle: () -> Void
    let end: () -> Void
    let dismiss: () -> Void

    var body: some View {
        let reading = display.reading
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 0) {
                HStack(spacing: 16) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.16), lineWidth: 4)
                        Circle().trim(from: 0, to: 1 - reading.progress)
                            .stroke(Ink.gold, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: reading.running ? "cup.and.saucer.fill" : "pause.fill")
                            .font(.system(size: 25, weight: .medium)).foregroundStyle(Ink.gold)
                    }.frame(width: 64, height: 64).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(reading.running ? "专注完成 · 休息中" : "休息已暂停")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.88))
                        Text(reading.text).font(.system(size: 36, weight: .semibold, design: .rounded))
                            .monospacedDigit().lineLimit(1).fixedSize()
                            .accessibilityLabel("休息剩余 " + reading.text)
                    }
                    Spacer(minLength: 0)
                }.padding(.leading, 4).frame(height: 66).overlay(WindowGrip())
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 24).background(.white.opacity(0.12), in: Circle())
                }.help("收起悬浮窗，保留休息计时").accessibilityLabel("收起休息悬浮窗")
            }
            HStack(spacing: 10) {
                Button(action: toggle) {
                    HStack(spacing: 6) {
                        Image(systemName: reading.running ? "pause.fill" : "play.fill").font(.system(size: 10))
                        Text(reading.running ? "暂停" : "继续")
                    }.frame(maxWidth: .infinity, minHeight: 32)
                        .foregroundStyle(Ink.deep).background(Ink.gold, in: Capsule())
                }
                Button(action: end) {
                    Text("结束休息").frame(maxWidth: .infinity, minHeight: 32)
                        .background(.white.opacity(0.13), in: Capsule())
                }
            }.font(.system(size: 13, weight: .semibold))
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .padding(.horizontal, 17)
        .frame(width: RestPanel.cardSize.width, height: RestPanel.cardSize.height)
        .background(
            LinearGradient(
                colors: [Ink.deep, Color(red: 0.06, green: 0.34, blue: 0.29)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.14)))
    }
}
