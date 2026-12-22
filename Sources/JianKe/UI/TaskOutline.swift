import SwiftUI

private struct RowFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
private struct DragPosition: Equatable {
    let id: String
    let point: CGPoint
}
struct TaskOutline: View {
    @ObservedObject var model: Journal
    let rows: [OutlineRow]
    let tree: TaskTree
    @GestureState private var mouse: DragPosition?
    @LocalState private var frames: [String: CGRect] = [:]
    private let space = "taskViewport"
    private func hint(_ position: DragPosition?, _ size: CGSize) -> DropHint? {
        guard let position, position.point.x >= -12, position.point.x <= size.width + 12,
            position.point.y >= -6, position.point.y <= size.height + 10
        else { return nil }
        if let last = rows.last, let lastFrame = frames[last.id], position.point.y > lastFrame.maxY {
            return DropHint(row: last.id, kind: .root, target: Placement(parent: nil))
        }
        return DropHint.resolve(source: position.id, point: position.point, frames: frames, tree: tree)
    }
    private func drag(_ id: String, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(space))
            .updating($mouse) { value, position, _ in position = DragPosition(id: id, point: value.location) }
            .onEnded { value in
                guard let drop = hint(DragPosition(id: id, point: value.location), size) else { return }
                model.move(id, to: drop.target)
            }
    }
    private func edge(_ height: CGFloat) -> Int {
        guard let point = mouse?.point, point.y >= -8, point.y <= height + 8 else { return 0 }
        return point.y <= 17 ? -1 : (point.y >= height - 17 ? 1 : 0)
    }
    private func scroll(_ direction: Int, _ height: CGFloat, _ reader: ScrollViewProxy) -> Bool {
        let visible = rows.indices.filter { i in
            guard let frame = frames[rows[i].id] else { return false }
            return frame.minY >= 0 && frame.maxY <= height
        }
        guard let i = direction < 0 ? visible.first : visible.last, rows.indices.contains(i + direction) else {
            return false
        }
        reader.scrollTo(rows[i + direction].id, anchor: direction < 0 ? .top : .bottom)
        return true
    }
    var body: some View {
        GeometryReader { viewport in
            let size = viewport.size
            let drop = hint(mouse, size)
            let direction = edge(size.height)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            line(row, size: size, drop: drop?.row == row.id ? drop?.kind : nil)
                                .id(row.id)
                        }
                        if mouse != nil {
                            Text("拖到这里移至顶层")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Ink.brand)
                                .frame(maxWidth: .infinity, minHeight: 30)
                                .background(
                                    drop?.kind == .root ? Ink.light : .clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                .coordinateSpace(name: space)
                .onPreferenceChange(RowFrames.self) { frames = $0 }
                .task(id: direction) {
                    guard direction != 0 else { return }
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
                        if !scroll(direction, size.height, reader) { return }
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let mouse, let source = tree.byID[mouse.id] {
                        let title = drop?.kind == .child ? "设为子任务" : (drop?.kind == .root ? "移至顶层" : "移动任务")
                        HStack(spacing: 5) {
                            Image(
                                systemName: drop?.kind == .child ? "arrow.turn.down.right" : "arrow.up.and.down"
                            )
                            Text(drop == nil ? source.title : title)
                                .lineLimit(1)
                        }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9).frame(height: 24)
                        .foregroundStyle(Ink.paper).background(Ink.brand, in: Capsule())
                        .frame(maxWidth: 132, alignment: .leading)
                        .offset(x: max(0, min(size.width - 132, mouse.point.x + 8)), y: mouse.point.y - 32)
                        .allowsHitTesting(false)
                    }
                }
            }
        }.frame(maxHeight: .infinity)
    }
    private func line(_ row: OutlineRow, size: CGSize, drop: DropKind?) -> some View {
        let inset = model.showDone ? 0 : min(row.inset, max(34, size.width - 290))
        let nested = drop == .child
        return TaskRow(model: model, row: row, drag: drag(row.id, size))
            .frame(minHeight: 45).padding(.leading, inset)
            .background(alignment: .leading) {
                if !model.showDone && inset > 0 {
                    Rectangle().fill(Ink.line).frame(width: 1).padding(.leading, inset - 8)
                }
            }
            .overlay(alignment: .bottom) { Divider().padding(.leading, inset + 36).opacity(0.48) }
            .opacity(mouse?.id == row.id ? 0.38 : 1)
            .background(nested ? Ink.light : Color.clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                if nested {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Ink.brand, lineWidth: 1.5)
                } else if let drop {
                    VStack(spacing: 0) {
                        if drop != .above { Spacer(minLength: 0) }
                        Capsule().fill(Ink.brand).frame(height: 2).padding(.leading, drop == .root ? 0 : inset)
                        if drop == .above { Spacer(minLength: 0) }
                    }
                }
            }
            .background(
                GeometryReader { g in
                    Color.clear.preference(key: RowFrames.self, value: [row.id: g.frame(in: .named(space))])
                })
    }
}

private struct LiveTaskTime: View {
    let model: Journal
    let id: String
    @ObservedObject var display: CountdownDisplay
    var body: some View {
        Text(focusClock(model.focusTotal(id))).foregroundStyle(Ink.brand).fontWeight(.semibold)
    }
}

private struct TaskRow<G: Gesture>: View {
    @ObservedObject var model: Journal
    let row: OutlineRow
    let drag: G
    var item: TaskItem { row.item }
    @FocusState private var editing: Bool
    @LocalState private var hover = false
    var playHint: String {
        guard model.session?.phase == .focus else { return "开始专注" }
        if model.active(item.id) { return "继续本轮专注" }
        return model.session?.running == true ? "切换到此任务，保留倒计时" : "切换到此任务并继续本轮"
    }
    var body: some View {
        HStack(spacing: 6) {
            if !model.showDone {
                if row.total > 0 {
                    let folded = model.collapsed.contains(item.id)
                    Button {
                        model.toggleBranch(item.id)
                    } label: {
                        Image(systemName: folded ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.brand)
                            .frame(width: 16, height: 30).contentShape(Rectangle())
                    }.help(folded ? "展开子任务" : "收起子任务")
                } else {
                    Canvas { context, size in
                        for x in [-2.3, 2.3] {
                            for y in [-4.6, 0.0, 4.6] {
                                let r = CGRect(
                                    x: size.width / 2 + x - 1.25, y: size.height / 2 + y - 1.25, width: 2.5,
                                    height: 2.5)
                                context.fill(
                                    Path(ellipseIn: r), with: .color(Ink.muted.opacity(hover ? 0.98 : 0.58)))
                            }
                        }
                    }.accessibilityLabel("拖动任务")
                        .frame(width: 16, height: 32).contentShape(Rectangle())
                        .gesture(drag).help("按住拖动排序，拖到另一条任务中央成为子任务")
                }
            }
            Button {
                model.change(item)
            } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .regular)).foregroundStyle(
                        item.done ? Ink.brand : Ink.muted
                    )
                    .frame(width: 23, height: 30).contentShape(Rectangle())
            }.help(item.done ? "撤销完成" : model.active(item.id) ? "完成并结束本轮" : "标记完成")
            if model.editing == item.id {
                TextField("待办名称", text: $model.editText).textFieldStyle(.plain).focused($editing)
                    .onAppear { editing = true }.onSubmit { model.saveEdit() }
                Button("保存") { model.saveEdit() }.foregroundStyle(Ink.brand)
                Button("取消") { model.editing = nil }
            } else {
                HStack(spacing: 5) {
                    Text(item.title).font(
                        .system(size: 14, weight: model.active(item.id) ? .semibold : .regular)
                    )
                    .foregroundStyle(item.done ? Ink.muted : Ink.text).strikethrough(item.done)
                    .lineLimit(2)
                    if let progress = row.progress {
                        Text(progress).font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit().foregroundStyle(Ink.brand)
                            .padding(.horizontal, 6).padding(.vertical, 3).background(Ink.light, in: Capsule())
                            .accessibilityLabel("已完成 \(row.completed) 项，共 \(row.total) 项子任务")
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, minHeight: 38, alignment: .leading).contentShape(Rectangle())
                    .gesture(drag, including: model.showDone ? .none : .all)
                    .simultaneousGesture(TapGesture(count: 2).onEnded { model.edit(item) })
                    .help(item.title + (model.showDone ? " · 双击编辑" : " · 拖动可排序或设为子任务，双击编辑"))
                let active = model.active(item.id)
                Group {
                    if active {
                        LiveTaskTime(model: model, id: item.id, display: model.countdown)
                    } else {
                        Text(focusClock(model.focusTotal(item.id))).foregroundStyle(Ink.muted)
                    }
                }.font(.system(size: 12, design: .rounded)).monospacedDigit().fixedSize()
                    .help("此任务累计专注时间，不含子任务 · 分:秒或时:分:秒")
                    .accessibilityLabel("累计专注 " + durationLabel(model.focusTotal(item.id)))
                if active && model.session?.running == true {
                    Image(systemName: "waveform").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Ink.paper).frame(width: 26, height: 26).background(
                            Ink.brand, in: Circle()
                        )
                        .help("正在专注此任务").accessibilityLabel("正在专注")
                } else if !item.done {
                    Button {
                        model.begin(item)
                    } label: {
                        Image(systemName: "play.fill").font(.system(size: 11))
                            .foregroundStyle(active ? Ink.paper : Ink.brand).frame(width: 26, height: 26)
                            .background(active ? Ink.brand : Ink.light, in: Circle()).contentShape(Rectangle())
                    }.help(playHint).accessibilityLabel(playHint + "，" + item.title)
                } else if !model.showDone {
                    Color.clear.frame(width: 26, height: 26)
                }
                Menu {
                    Button("编辑名称") { model.edit(item) }
                    if item.parent != nil {
                        Button("移至顶层") { model.move(item.id, to: Placement(parent: nil)) }
                    }
                    Button("删除待办…", role: .destructive) { model.requestDeletion(item) }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 21, height: 24).foregroundStyle(Ink.muted)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多操作")
            }
        }.padding(.horizontal, 3).frame(minHeight: 43)
            .background(hover ? Ink.light.opacity(0.42) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .onHover { hover = $0 }
    }
}
