import SwiftUI

struct MainView: View {
    @ObservedObject var model: Journal
    var heading: String {
        if model.showSettings { return "计时设置" }
        return model.viewingStats ? "统计" : "简刻"
    }
    var top: some View {
        HStack(spacing: 8) {
            if model.showSettings || model.viewingStats {
                Glyph("chevron.left", "返回清单") { model.home() }
            }
            HStack(spacing: 8) {
                if !model.showSettings && !model.viewingStats {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 21)).foregroundStyle(
                        Ink.brand)
                }
                Text(heading).font(.system(size: 18, weight: .bold))
                if !model.viewingStats && !model.showSettings {
                    let c = Calendar.current
                    let now = model.time().wall
                    let weekday = ["日", "一", "二", "三", "四", "五", "六"][c.component(.weekday, from: now) - 1]
                    Text("\(c.component(.month,from:now))月\(c.component(.day,from:now))日  周\(weekday)")
                        .foregroundStyle(Ink.muted).font(.system(size: 12)).padding(.leading, 3)
                }
                Spacer()
            }.frame(maxWidth: .infinity, minHeight: 33).overlay(WindowGrip())
            if !model.viewingStats && !model.showSettings {
                Glyph("chart.bar", "查看统计") { model.showStats() }
                Glyph("slider.horizontal.3", "设置专注和休息时长") { model.showSettings = true }
            }
            Glyph("xmark", "收起到菜单栏") { model.onHide?() }
        }.frame(height: 33)
    }
    var body: some View {
        GeometryReader { frame in
            panel(compact: frame.size.height < 520)
        }
    }
    private func panel(compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 12) {
            top
            if let warning = model.warning {
                HStack {
                    Text(warning).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Glyph("xmark", "关闭提示") { model.warning = nil }
                }.padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Ink.gold.opacity(0.2), in: RoundedRectangle(cornerRadius: 9))
            }
            if model.showSettings {
                GeometryReader { size in
                    ScrollView {
                        PreferencesView(model: model, values: model.prefs)
                            .frame(minHeight: size.size.height, alignment: .top)
                    }.scrollBounceBehavior(.basedOnSize)
                }
            } else if model.viewingStats {
                LiveStats(model: model, display: model.countdown, compact: compact)
            } else {
                Dashboard(model: model, compact: compact)
            }
        }
        .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .buttonStyle(.plain).foregroundStyle(Ink.text).tint(Ink.brand)
        .background(Ink.paper)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ink.line, lineWidth: 1))
        .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
        .onExitCommand {
            if model.editing != nil {
                model.editing = nil
            } else if model.showSettings || model.viewingStats {
                model.home()
            } else {
                model.onHide?()
            }
        }
    }
}
struct Dashboard: View {
    @ObservedObject var model: Journal
    let compact: Bool
    @FocusState private var typing: Bool
    var open: [TaskItem] { model.items.filter { !$0.done } }
    var done: [TaskItem] { model.items.filter { $0.done } }
    var tree: TaskTree { TaskTree(model.items) }
    var rows: [OutlineRow] {
        let outline = tree
        if model.showDone {
            return done.sorted { ($0.completed ?? .distantPast) > ($1.completed ?? .distantPast) }.map {
                outline.row($0)
            }
        }
        return outline.pending(collapsed: model.collapsed)
    }
    func tab(_ completed: Bool, _ title: String, _ count: Int) -> some View {
        let selected = model.showDone == completed
        return Button {
            model.showDone = completed
            model.editing = nil
        } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 14, weight: selected ? .bold : .medium))
                Text(String(count)).font(.system(size: 11, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 6).frame(height: 18)
                    .background(selected ? Ink.light : Ink.line.opacity(0.45), in: Capsule())
            }.foregroundStyle(selected ? Ink.brand : Ink.muted)
        }
    }
    var body: some View {
        TimerView(model: model, display: model.countdown, compact: compact)
        if model.notificationsOff {
            HStack {
                Image(systemName: "bell.slash")
                Text("系统通知不可用，仅在应用内提示。")
                Spacer()
                Button("打开设置") { openNotificationSettings() }.foregroundStyle(Ink.brand)
            }.font(.system(size: 12)).foregroundStyle(Ink.muted)
        }
        HStack(spacing: 19) {
            tab(false, "待办", open.count)
            tab(true, "已完成", done.count)
            Spacer()
            Label("累计专注", systemImage: "clock").font(.system(size: 11)).foregroundStyle(Ink.muted)
                .help("每项任务单独累计，不含子任务的时间")
        }.padding(.top, 4)
        if !model.showDone {
            HStack(spacing: 9) {
                Image(systemName: "plus").font(.system(size: 15, weight: .medium)).foregroundStyle(Ink.brand)
                TextField("添加待办，按回车保存", text: $model.draft)
                    .textFieldStyle(.plain).font(.system(size: 14)).focused($typing)
                    .onAppear { typing = true }
                    .onSubmit { model.addItem() }
                Button {
                    model.addItem()
                    typing = true
                } label: {
                    Image(systemName: model.draft.isEmpty ? "return" : "arrow.up.circle.fill")
                        .font(.system(size: model.draft.isEmpty ? 13 : 20, weight: .medium))
                        .foregroundStyle(model.draft.isEmpty ? Ink.muted : Ink.brand).frame(
                            width: 24, height: 24)
                }.help("添加待办").accessibilityLabel("添加待办")
            }.padding(.horizontal, 12).frame(height: 42)
                .background(Ink.field, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(typing ? Ink.brand : Ink.line))
                .contentShape(Rectangle()).onTapGesture { typing = true }
        }
        if rows.isEmpty {
            VStack(spacing: 9) {
                Spacer(minLength: 2)
                if !compact {
                    ZStack {
                        Circle().fill(Ink.light).frame(width: 54, height: 54)
                        Image(systemName: model.showDone ? "checkmark.circle" : "checklist")
                            .font(.system(size: 25, weight: .regular)).foregroundStyle(Ink.brand)
                    }
                }
                Text(model.showDone ? "还没有完成记录" : (done.isEmpty ? "想先做哪件事？" : "待办都完成了"))
                    .font(.system(size: 14, weight: .semibold))
                Text(model.showDone ? "勾选完成的任务会出现在这里" : "写下待办，或直接开始自由专注")
                    .font(.system(size: 12)).foregroundStyle(Ink.muted)
                Spacer(minLength: 4)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TaskOutline(model: model, rows: rows, tree: tree).id(model.showDone)
        }
        TodaySummary(model: model, display: model.countdown)
    }
}

private struct TodaySummary: View {
    @ObservedObject var model: Journal
    @ObservedObject var display: CountdownDisplay
    var body: some View {
        let today = model.today
        Button {
            model.showStats()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "chart.bar.fill").foregroundStyle(Ink.brand)
                Text("今日").fontWeight(.semibold)
                Spacer()
                Text("完成 \(today.completed) 项")
                Text("·").foregroundStyle(Ink.muted)
                Text("专注 " + focusClock(today.seconds)).monospacedDigit()
                Text("·").foregroundStyle(Ink.muted)
                Text("\(today.rounds) 轮")
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(
                    Ink.brand)
            }.font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.85)
                .padding(.horizontal, 12).frame(height: 39).background(
                    Ink.light, in: RoundedRectangle(cornerRadius: 11))
        }.help("日、周、月统计")
    }
}
