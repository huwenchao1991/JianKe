import SwiftUI

private struct FocusSelector: View {
    @ObservedObject var model: Journal
    var body: some View {
        let title = model.selectedItem?.title ?? "自由专注"
        Menu {
            Picker(
                "选择专注任务",
                selection: Binding(
                    get: { model.focusID ?? "" },
                    set: { id in
                        if id.isEmpty {
                            model.chooseTask(nil)
                        } else if let task = model.items.first(where: { $0.id == id }) {
                            model.chooseTask(task)
                        }
                    })
            ) {
                Text("自由专注").tag("")
                ForEach(TaskTree(model.items).pending(collapsed: []).filter { !$0.item.done }) { row in
                    Text(String(repeating: "　", count: min(row.depth, 5)) + row.item.title).tag(row.id)
                }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 18, weight: .bold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }.foregroundStyle(.white).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.white)
            .help(title + " · 选择专注任务").accessibilityLabel("选择专注任务，当前为" + title)
    }
}

struct TimerView: View {
    @ObservedObject var model: Journal
    @ObservedObject var display: CountdownDisplay
    let compact: Bool
    var s: Session? { model.session }
    var phase: Phase? { s?.phase }
    var title: String {
        switch phase {
        case .rest: return "休息一下"
        case .ready: return "专注完成"
        case .rested: return "休息结束"
        default: return model.currentTitle
        }
    }
    var subtitle: String {
        switch phase {
        case .ready: return "该放松一下了"
        case .rested: return "准备好下一轮了吗？"
        case .rest: return s?.running == true ? "放松双眼，起身走走" : "休息已暂停"
        case .focus: return s?.running == true ? "正在专注 · \(Int((s?.length ?? 0)/60)) 分钟" : "专注已暂停"
        case nil: return "专注 \(model.prefs.focus) 分钟 · 休息 \(model.prefs.rest) 分钟"
        }
    }
    @ViewBuilder func pill(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
                Text(title).font(.system(size: 13, weight: .semibold))
            }.padding(.horizontal, 13).frame(height: 32)
                .foregroundStyle(Ink.deep).background(phase == .rest ? Ink.gold : Ink.mint, in: Capsule())
        }
    }
    @ViewBuilder var controls: some View {
        switch phase {
        case nil: pill("开始专注", "play.fill") { model.begin() }
        case .focus, .rest:
            let on = s?.running == true
            pill(on ? "暂停" : "继续", on ? "pause.fill" : "play.fill") {
                if on { model.pause() } else { model.resume() }
            }
            Button("结束") { model.stop() }.foregroundStyle(.white.opacity(0.98))
                .help(phase == .rest ? "结束休息" : "保留已专注时间，结束本轮")
        case .ready:
            pill("休息 \(model.prefs.rest) 分钟", "cup.and.saucer.fill") { model.startBreak() }
            Button("跳过") { model.stop() }
        case .rested:
            pill("再来一轮", "play.fill") { model.again() }
            Button("结束") { model.stop() }
        }
    }
    func ring(_ reading: CountdownReading) -> some View {
        let progress = reading.progress
        let tint = phase == .rest ? Ink.gold : Ink.mint
        return ZStack {
            Circle().stroke(.white.opacity(0.16), lineWidth: 4)
            Circle().trim(from: 0, to: min(1, progress)).stroke(
                tint, style: StrokeStyle(lineWidth: 4, lineCap: .round)
            )
            .rotationEffect(.degrees(-90))
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                context.translateBy(x: center.x, y: center.y)
                for i in 0..<60 {
                    let big = i % 5 == 0
                    let rect = CGRect(
                        x: big ? -0.85 : -0.5, y: -center.y + 6, width: big ? 1.7 : 1, height: big ? 4 : 2)
                    context.fill(Path(rect), with: .color(.white.opacity(big ? 0.68 : 0.3)))
                    context.rotate(by: .degrees(6))
                }
            }
            if phase == .ready || phase == .rested {
                Image(systemName: "checkmark").font(.system(size: 35, weight: .medium)).foregroundStyle(tint)
            } else {
                Text(reading.text)
                    .font(.system(size: reading.seconds >= 6000 ? 21 : 25, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Circle().fill(Ink.gold).frame(width: 8, height: 8)
                    .offset(y: -52).rotationEffect(.degrees(progress * 360))
            }
        }.frame(width: 104, height: 104)
    }
    var body: some View {
        HStack(spacing: 18) {
            ring(display.reading)
            VStack(alignment: .leading, spacing: 6) {
                if phase == nil || phase == .focus {
                    FocusSelector(model: model)
                } else if phase == .rest {
                    Button {
                        model.onShowRest?()
                    } label: {
                        HStack(spacing: 7) {
                            Text(title).font(.system(size: 18, weight: .bold))
                            Image(systemName: "macwindow.on.rectangle").font(.system(size: 13, weight: .medium))
                        }.contentShape(Rectangle())
                    }.help("显示休息悬浮窗").accessibilityLabel("显示休息悬浮窗")
                } else {
                    Text(title).font(.system(size: 18, weight: .bold)).lineLimit(1).help(title)
                }
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
                HStack(spacing: 16) { controls }.font(.system(size: 13, weight: .medium)).padding(.top, 8)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 18).frame(height: compact ? 122 : 144)
        .background(
            LinearGradient(
                colors: [Ink.deep, Color(red: 0.063, green: 0.35, blue: 0.30)], startPoint: .topLeading,
                endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
