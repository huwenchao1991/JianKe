import AppKit
import SQLite3
import SwiftUI

final class TestTime {
    var now: Date
    var elapsed: Double = 0
    init(_ date: Date) { now = date }
    func tick(_ amount: Double) {
        elapsed += amount
        now = now.addingTimeInterval(amount)
    }
    func snapshot() -> Moment { Moment(wall: now, seconds: elapsed) }
}

@main
struct Tests {
    @MainActor static func main() throws {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let db = dir.appendingPathComponent("Test-" + UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: db) }
        var count = 0
        func expect(_ ok: Bool, _ title: String) {
            if !ok {
                print("FAIL " + title)
                exit(1)
            }
            count += 1
            print("PASS " + title)
        }
        let fm = FileManager.default
        let sandbox = dir.appendingPathComponent("Install-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: sandbox, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: sandbox) }
        let localApp = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/简刻.app")
        expect(
            Installation.isInstalled(Installation.application) && Installation.isInstalled(localApp),
            "系统和个人应用程序目录均直接启动")
        let installer = Installation(
            source: URL(fileURLWithPath: CommandLine.arguments[2]),
            destination: sandbox.appendingPathComponent("简刻.app"))
        expect(
            !Installation.isInstalled(installer.source)
                && !Installation.isInstalled(URL(fileURLWithPath: "/Volumes/简刻 1.1.1/简刻.app"))
                && !Installation.isInstalled(URL(fileURLWithPath: "/Applications-old/简刻.app")),
            "安装镜像和未安装副本触发提示")
        let initial = try installer.action()
        expect(initial == .copy && !fm.fileExists(atPath: installer.destination.path), "询问复制前不写入目标目录")
        try installer.install(initial)
        expect(try installer.action() == .open, "复制后验证签名，同版本直接打开")
        var rejected = false
        do { try installer.install(initial) } catch Installation.Failure.changed { rejected = true }
        expect(
            rejected && (try? fm.contentsOfDirectory(atPath: sandbox.path)) == ["简刻.app"],
            "复制期间目标变化时保留原应用并清理临时文件")
        let link = sandbox.appendingPathComponent("Link.app")
        try fm.createSymbolicLink(at: link, withDestinationURL: installer.destination)
        var blocked = false
        do { _ = try Installation(source: installer.source, destination: link).action() } catch Installation
            .Failure.occupied
        { blocked = true }
        expect(blocked, "拒绝跟随目标符号链接覆盖其他目录")
        try Data("unrelated".utf8).write(
            to: installer.destination.appendingPathComponent("Contents/Info.plist"))
        blocked = false
        do { _ = try installer.action() } catch Installation.Failure.occupied { blocked = true }
        expect(blocked, "不覆盖同名的无关或损坏文件")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let d = calendar.date(from: DateComponents(year: 2026, month: 5, day: 31, hour: 23, minute: 50))!
        try testMenuClock(start: d, dir: dir, expect: expect)
        try testRestWindow(start: d, dir: dir, expect: expect)
        try testTaskFocus(start: d, expect: expect)
        try testLiveDisplay(start: d, expect: expect)
        let clock = TestTime(d)
        let store = try Store(path: db.path)
        let m = try Journal(store: store, time: clock.snapshot)
        var emitted = 0
        m.onPhase = { _, _, finished in if finished { emitted += 1 } }
        m.draft = "   "
        m.addItem()
        expect(m.items.isEmpty, "忽略空白待办")
        m.draft = "  编辑 ‘报告’ ☕️  "
        m.addItem()
        expect(m.items.first?.title == "编辑 ‘报告’ ☕️", "添加中文与 emoji，清理空格")
        m.edit(m.items[0])
        m.editText = "修改论文"
        m.saveEdit()
        expect(m.items[0].title == "修改论文", "编辑待办")
        let work = m.items[0]
        m.begin(work)
        clock.tick(600)
        m.pause(true)
        expect(m.remaining() == 900 && m.session?.running == false, "模拟睡眠暂停，保留剩余 15 分钟")
        clock.tick(300)
        m.resume()
        clock.tick(905)
        m.reconcile()
        m.reconcile()
        expect(emitted == 1 && m.session?.phase == .rest && m.remaining() == 300, "延迟回调只完成一次，自动开始完整的休息倒计时")
        m.change(work)
        expect(m.items[0].done && m.session?.phase == .rest, "完成待办后仍可休息")
        for unit in Period.Unit.allCases {
            let prev = try store.report(Period(unit, at: d))
            let next = try store.report(Period(unit, at: clock.now))
            expect(
                prev.seconds == 600 && prev.completed == 0 && prev.rounds == 0, "前一" + unit.title + "统计 10 分钟")
            expect(
                next.seconds == 900 && next.completed == 1 && next.rounds == 1,
                "后一" + unit.title + "统计 15 分钟并计一轮")
        }
        clock.tick(300)
        m.reconcile()
        expect(m.session?.phase == .rested && emitted == 2 && m.today.seconds == 900, "休息到点不计为专注")
        m.stop()
        m.change(m.items[0])
        expect(!m.items[0].done && m.today.completed == 0, "撤销完成和更新统计")
        m.begin(m.items[0])
        clock.tick(43)
        m.stop()
        expect(m.today.seconds == 943 && m.today.rounds == 1, "提前结束计时，保留时长但不加轮数")
        m.begin()
        clock.tick(60)
        m.begin(work)
        expect(m.active(work.id) && m.remaining() == 1440 && m.focusTotal("") == 60, "从自由专注直接切换到待办，保留已用时间")
        clock.tick(2)
        var promptTitle = ""
        var promptMessage = ""
        var confirm: (() -> Void)?
        m.onConfirmDelete = { title, message, accept in
            promptTitle = title
            promptMessage = message
            confirm = accept
        }
        m.draft = "还没提交的输入"
        m.requestDeletion(work)
        expect(
            promptTitle.contains(work.title) && promptMessage.contains("本轮专注将结束") && confirm != nil,
            "删除弹窗指明待办名称和计时影响")
        confirm = nil
        expect(
            m.session?.running == true && m.draft == "还没提交的输入" && (try? store.items()) == [work],
            "取消删除不改变清单、草稿和计时")
        m.requestDeletion(work)
        confirm?()
        expect(m.today.seconds == 1005 && m.items.isEmpty && m.session == nil, "删除正在专注的任务并保留历史")
        confirm?()
        expect(m.today.seconds == 1005 && m.items.isEmpty, "已失效的确认不会重复写入")
        m.savePrefs(Preferences(focus: 45, rest: 10))
        m.begin()
        clock.tick(80)
        m.pause()
        let restored = try Journal(store: Store(path: db.path), time: clock.snapshot)
        expect(
            restored.remaining() == 2620 && restored.prefs.rest == 10 && restored.today.seconds == 1085,
            "数据库重开后恢复暂停与时长设置")
        restored.resume()
        clock.tick(10000)
        let crash = try Journal(store: Store(path: db.path), time: clock.snapshot)
        expect(
            crash.session?.running == false && crash.remaining() == 2620 && crash.today.seconds == 1085,
            "异常中断不增加未知时长")
        let tz = TimeZone(identifier: "America/New_York")!
        let iso = ISO8601DateFormatter()
        for (day, n) in [("2026-03-08T12:00:00Z", 23), ("2026-11-01T12:00:00Z", 25)] {
            let p = Period(.day, at: iso.date(from: day)!, zone: tz)
            expect(p.edges.count == n + 1, "夏令时日期分成 \(n) 个小时")
        }
        do {
            try store.transaction {
                try store.add("回滚", id: "same")
                try store.add("重复", id: "same")
            }
        } catch {}
        expect(try store.items().isEmpty, "数据库事务失败时整体回滚")
        let legacy = dir.appendingPathComponent("Old-" + UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: legacy) }
        var old: OpaquePointer?
        guard sqlite3_open(legacy.path, &old) == SQLITE_OK else { exit(2) }
        let seed = """
            PRAGMA user_version=1;
            CREATE TABLE tasks(id TEXT PRIMARY KEY,title TEXT NOT NULL,created REAL NOT NULL,completed REAL,deleted REAL);
            INSERT INTO tasks VALUES ('root','项目',100,NULL,NULL),('second','另一个项目',99,NULL,NULL),
                ('a','甲',98,NULL,NULL),('b','乙',97,NULL,NULL),('c','丙',96,NULL,NULL),
                ('d','丁',95,NULL,NULL),('e','戊',94,NULL,NULL),('f','己',93,NULL,NULL),
                ('removed','已删除',90,NULL,101),('finished','已完成',91,102,NULL);
            CREATE TABLE spans(task TEXT REFERENCES tasks(id),started REAL NOT NULL,ended REAL NOT NULL);
            INSERT INTO spans VALUES('root',100,110);
            """
        guard sqlite3_exec(old, seed, nil, nil, nil) == SQLITE_OK else { exit(3) }
        sqlite3_close(old)
        let db2 = try Store(path: legacy.path)
        let test = try Journal(store: db2, time: clock.snapshot)
        func current(_ id: String) -> TaskItem { test.items.first { $0.id == id }! }
        func currentTree() -> TaskTree { TaskTree(test.items) }
        func tally(_ key: String) -> String? { currentTree().row(current(key)).progress }
        func rows() -> [OutlineRow] { currentTree().pending(collapsed: test.collapsed) }
        expect(
            rows().map(\.id) == ["root", "second", "a", "b", "c", "d", "e", "f"] && current("finished").done,
            "旧版迁移保留任务、排序、完成和删除状态")
        let oldSummary = try db2.report(Period(.day, at: Date(timeIntervalSince1970: 100)))
        expect(
            oldSummary.seconds == 10 && oldSummary.completed == 1 && test.focusTotal("root") == 10,
            "迁移前的统计记录不变，历史时长显示在对应任务")
        let frames = ["root": CGRect(x: 0, y: 0, width: 370, height: 45)]
        let drop = DropHint.resolve(
            source: "a", point: CGPoint(x: 122, y: 20), frames: frames, tree: currentTree())
        expect(drop?.target == Placement(parent: "root") && drop?.kind == .child, "拖到行中心建立父子关系")
        let over = DropHint.resolve(
            source: "second", point: CGPoint(x: 130, y: 3), frames: frames, tree: currentTree())
        expect(over?.target == Placement(parent: nil, before: "root") && over?.kind == .above, "拖到行上缘在同级插入")
        let under = DropHint.resolve(
            source: "a", point: CGPoint(x: 120, y: 43), frames: frames, tree: currentTree())
        expect(under?.target == Placement(parent: nil, before: "second") && under?.kind == .below, "拖到行下缘调整次序")
        for id in ["a", "b", "c", "d", "e", "f"] { test.move(id, to: Placement(parent: "root")) }
        expect(tally("root") == "[0/6]" && rows().map(\.depth) == [0, 1, 1, 1, 1, 1, 1, 0], "六条子任务按拖入顺序缩进")
        test.change(current("a"))
        test.change(current("c"))
        expect(tally("root") == "[2/6]" && rows().count == 8 && !current("root").done, "完成两条显示 [2/6] 且保留可撤销的子项")
        test.toggleBranch("root")
        expect(rows().count == 2 && rows().first?.progress == "[2/6]", "收起父项时进度保持")
        test.change(current("a"))
        expect(tally("root") == "[1/6]", "折叠时撤销完成同步更新进度")
        test.toggleBranch("root")
        test.move("b", to: Placement(parent: "root", before: "a"))
        expect(rows()[1].id == "b" && tally("root") == "[1/6]", "同级拖动排序不重复计数")
        test.move("c", to: Placement(parent: "second"))
        expect(tally("root") == "[0/5]" && tally("second") == "[1/1]", "已完成子项换父项时两边都更新")
        test.move("second", to: Placement(parent: "b"))
        expect(tally("b") == "[0/1]" && rows().first(where: { $0.id == "c" })?.depth == 3, "拖动父任务会带走所有后代")
        test.move("root", to: Placement(parent: "c"))
        test.move("d", to: Placement(parent: "d"))
        expect(current("root").parent == nil && current("d").parent == "root", "拒绝循环和自引用")
        test.move("second", to: Placement(parent: nil, before: "root"))
        expect(rows().first?.id == "second" && tally("b") == nil, "恢复顶层，最后一个子项移出后隐藏进度")
        let reloaded = try Store(path: legacy.path)
        expect(try reloaded.items() == test.items, "数据库再次打开保留层级、顺序和状态")
        test.begin(current("d"))
        clock.tick(60)
        test.move("d", to: Placement(parent: "second"))
        expect(test.active("d") && test.remaining() == 1440, "拖动不影响专注计时")
        test.onConfirmDelete = m.onConfirmDelete
        test.requestDeletion(current("second"))
        expect(
            promptMessage.contains("2 个直接子任务") && promptMessage.contains("上移一级")
                && !promptMessage.contains("专注将结束") && current("d").parent == "second",
            "删除父任务前提示子任务数和保留方式")
        confirm?()
        expect(
            current("d").parent == nil && current("c").parent == nil && test.active("d"), "删除父任务提升子项，不中断子任务计时")
        test.stop()
        test.requestDeletion(current("b"))
        confirm?()
        expect(tally("root") == "[0/3]", "删除子项后分母立即更新")
        test.showDone = true
        test.requestDeletion(current("c"))
        expect(current("c").done && promptMessage == "历史统计会保留。", "已完成任务同样要求确认")
        confirm?()
        expect(!test.items.contains(where: { $0.id == "c" }), "确认后删除选中的已完成任务")
        let visible = CGRect(x: -1600, y: 10, width: 1600, height: 960)
        let oldPos = CGPoint(x: -1000, y: 250)
        expect(PanelPosition.fit(origin: oldPos, area: visible).origin == oldPos, "副屏上的位置保持不变")
        expect(
            visible.contains(PanelPosition.fit(origin: CGPoint(x: -12, y: -300), area: visible)), "屏幕变化后窗口完整可见")
        let large = CGSize(width: 710, height: 684)
        expect(
            PanelPosition.fit(origin: oldPos, area: visible, size: large)
                == CGRect(origin: oldPos, size: large),
            "保留用户调整的宽度和高度")
        expect(
            PanelPosition.fit(origin: oldPos, area: visible, size: .zero).size == PanelPosition.minimum,
            "缩小至最小尺寸后仍可操作")
        let smallScreen = CGRect(x: 0, y: 0, width: 600, height: 500)
        expect(
            PanelPosition.fit(origin: oldPos, area: smallScreen, size: large) == smallScreen,
            "断开大屏后按当前屏幕缩小窗口")
        let straddling = CGRect(x: -230, y: 20, width: 710, height: 450)
        expect(
            PanelPosition.preferredScreen(for: straddling, in: [visible, smallScreen]) == smallScreen,
            "跨屏窗口根据实际尺寸选择可见面积最大的屏幕")
        let f = try Store(path: ":memory:")
        let tc = TestTime(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))!)
        var demo = try Journal(store: f, time: tc.snapshot)
        func render(_ name: String, _ dark: Bool = false, size: CGSize = PanelPosition.initial) throws {
            let content = MainView(model: demo).environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: content)
            host.sizingOptions = []
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.setFrameSize(size)
            host.layoutSubtreeIfNeeded()
            let pic = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: pic)
            try pic.representation(using: .png, properties: [:])!.write(
                to: dir.appendingPathComponent(name + ".png"))
        }
        try render("empty")
        for title in ["整理本周读书笔记", "确认明天的会议时间", "校对第二章", "完成月度总结", "准备项目汇报"] {
            demo.draft = title
            demo.addItem()
        }
        let item = demo.items[0]
        for i in 0..<16 {
            let end = tc.now.addingTimeInterval(-Double(i) * 86400 - 1300)
            let task = demo.items[i % 4].id
            try f.record(task, start: end.addingTimeInterval(-Double(((i * 19 + 21) % 53 + 25) * 60)), end: end)
            try f.finish(Session(task: task, phase: .focus, length: 1500), at: end)
        }
        demo = try Journal(store: f, time: tc.snapshot)
        demo.change(demo.items.last!)
        try render("list")
        try render("wide", size: large)
        demo.notificationsOff = true
        try render("compact", size: PanelPosition.minimum)
        demo.notificationsOff = false
        demo.begin(item)
        tc.tick(388)
        demo.refreshCountdown()
        demo.refresh()
        try render("running")
        try render("dark", true)
        demo.pause()
        try render("paused")
        demo.resume()
        tc.tick(1200)
        demo.reconcile()
        try render("rest")
        demo.showStats(Period(.week, at: tc.now))
        try render("week")
        demo.showStats(Period(.month, at: tc.now))
        try render("month")
        try render("compact-month", size: PanelPosition.minimum)
        demo.showStats(Period(.day, at: tc.now))
        try render("day")
        demo.home()
        demo.showSettings = true
        try render("settings")
        try render("compact-settings", size: PanelPosition.minimum)
        demo.home()
        for task in demo.items.dropFirst() { demo.move(task.id, to: Placement(parent: item.id)) }
        demo.change(demo.items.first { $0.title == "校对第二章" }!)
        demo.begin(demo.items.first { $0.title == "完成月度总结" }!)
        tc.tick(95)
        demo.refreshCountdown()
        try render("subtasks")
        try render("compact-subtasks", size: PanelPosition.minimum)
        demo.edit(item)
        demo.editText = "准备下周一项目汇报并核对本周项目里程碑完成情况"
        demo.saveEdit()
        demo.begin(item)
        tc.tick(38)
        demo.refreshCountdown()
        try render("compact-long", size: PanelPosition.minimum)
        demo.toggleBranch(item.id)
        try render("folded")
        expect(demo.warning == nil, "清单、计时、统计和设置均完成渲染")
        print("通过 \(count) 项检查")
    }

    @MainActor static func testTaskFocus(start: Date, expect: (Bool, String) -> Void) throws {
        let time = TestTime(start)
        let db = try Store(path: ":memory:")
        try db.add("项目", id: "a", now: start)
        try db.add("子任务", id: "b", now: start)
        try db.move("b", to: Placement(parent: "a"))
        let m = try Journal(store: db, time: time.snapshot)
        let a = m.items.first { $0.id == "a" }!
        let b = m.items.first { $0.id == "b" }!
        var alarms = 0
        m.onPhase = { _, _, _ in alarms += 1 }
        m.chooseTask(a)
        expect(m.session == nil && m.selectedItem == a && alarms == 0, "开始前可选择待办，不提前计时")
        m.begin()
        let round = m.session?.id
        expect(m.active("a") && m.remaining() == 1500 && m.selectedID == nil, "从顶部开始时关联所选任务")
        m.showStats()
        time.tick(240)
        expect(
            m.focusTotal("a") == 240 && m.detail?.tasks["a"]?.seconds == 240 && m.today.seconds == 240,
            "未暂停时实时显示任务、今日及明细时长")
        m.refresh()
        expect(try db.focusTotals().isEmpty && m.detail?.seconds == 240, "刷新统计不会写入或重复累计进行中的时间")
        m.begin(b)
        expect(
            m.session?.id == round && m.active("b") && m.remaining() == 1260 && alarms == 1,
            "点击另一行切换任务，沿用本轮倒计时和提醒")
        time.tick(420)
        m.begin(b)
        expect(
            m.remaining() == 840 && m.focusTotal("a") == 240 && m.focusTotal("b") == 420 && alarms == 1,
            "重复选择同一任务不重启，父子任务各自累计")
        expect(
            try db.focusTotals() == ["a": 240] && m.detail?.tasks["b"]?.seconds == 360,
            "切换前的分段已写入，跨午夜的进行中分段按天裁剪")
        m.pause()
        m.chooseTask(nil)
        time.tick(60)
        expect(
            m.session?.running == false && m.focusID == nil && m.remaining() == 840 && m.focusTotal("") == 0,
            "暂停时更改顶部选择仍保持暂停，暂停时长不计入")
        m.resume()
        time.tick(70)
        m.chooseTask(a)
        expect(
            m.session?.id == round && m.remaining() == 770 && m.focusTotal("") == 70 && m.active("a"),
            "运行中从顶部切回原任务，自由专注单列")
        time.tick(770)
        m.reconcile()
        m.reconcile()
        let expected: [String: Double] = ["a": 1010, "b": 420, "": 70]
        expect(try db.focusTotals() == expected && m.session?.phase == .rest, "切换多次后按实际时间分段，合计恰好一轮")
        for unit in Period.Unit.allCases {
            m.showStats(Period(unit, at: start))
            expect(
                m.detail?.tasks["a"]?.seconds == 240 && m.detail?.tasks["b"]?.seconds == 360
                    && m.detail?.rounds == 0,
                "前一" + unit.title + "按任务分摊，未提前计轮")
            m.showStats(Period(unit, at: time.now))
            expect(
                m.detail?.seconds == 900 && m.detail?.tasks["a"]?.seconds == 770
                    && m.detail?.tasks["b"]?.seconds == 60 && m.detail?.tasks[""]?.seconds == 70
                    && m.detail?.tasks["a"]?.rounds == 1 && m.detail?.rounds == 1,
                "后一" + unit.title + "按任务分摊，结束时只计一轮")
            expect(
                m.detail?.ranked.map(\.id) == ["a", "", "b"] && m.focusTotal("a") == 1010,
                unit.title + "明细按本期排序，累计列保留跨期时长")
        }
        time.tick(45)
        m.begin(b)
        expect(
            m.session?.id != round && m.remaining() == 1500 && m.active("b") && m.today.seconds == 900,
            "休息中点待办可立即开始新一轮，跳过的休息不计入")
        time.tick(12)
        m.pause()
        time.tick(93)
        m.begin(a)
        expect(
            m.session?.running == true && m.active("a") && m.remaining() == 1488 && m.focusTotal("b") == 432,
            "暂停时点待办按钮切换并继续，保留剩余时间")
        time.tick(9)
        m.edit(a)
        m.editText = "新名称"
        m.saveEdit()
        m.move("b", to: Placement(parent: nil))
        expect(
            m.currentTitle == "新名称" && m.focusTotal("a") == 1019 && m.focusTotal("b") == 432,
            "重命名和移动按任务标识保留历史")
        m.change(a)
        m.chooseTask(b)
        m.change(b)
        expect(m.session == nil && m.selectedItem == nil && m.focusTotal("a") == 1019, "完成任务保存时长，已完成的预选任务自动清空")
        m.begin(a)
        expect(m.session == nil, "过时的按钮不能启动已完成的待办")
        m.onConfirmDelete = { _, _, accept in accept() }
        m.requestDeletion(b)
        let reopened = try Journal(store: db, time: time.snapshot)
        expect(
            reopened.focusTotal("a") == 1019 && reopened.focusTotal("b") == 432
                && reopened.today.tasks["b"]?.seconds == 72,
            "重开后保留已完成和已删除任务的历史统计")
        expect(
            focusClock(0) == "00:00" && focusClock(91.9) == "01:31" && focusClock(3661) == "1:01:01"
                && focusClock(360001) == "100:00:01", "累计时长支持分钟、跨小时和超过百小时")
        let split = try Store(path: ":memory:")
        try split.add("同名", id: "x", now: start)
        try split.add("同名", id: "y", now: start)
        let quick = try Journal(store: split, time: time.snapshot)
        for i in 0..<16 {
            quick.begin(quick.items[i % 2])
            time.tick(0.25)
        }
        quick.pause()
        let paused = try Journal(store: split, time: time.snapshot)
        expect(
            paused.focusID == quick.focusID && paused.remaining() == 1496 && paused.focusTotal("x") == 2
                && paused.focusTotal("y") == 2,
            "同名任务快速切换按 ID 分开累计，重开后保留暂停时的任务和进度")
    }

    @MainActor static func testLiveDisplay(start: Date, expect: (Bool, String) -> Void) throws {
        let time = TestTime(start)
        let m = try Journal(store: Store(path: ":memory:"), time: time.snapshot)
        m.draft = "计时测试"
        m.addItem()
        m.begin(m.items[0])
        // Render the same host across ticks. Only the display publishes a change.
        func host() -> NSHostingView<MainView> {
            let view = NSHostingView(rootView: MainView(model: m))
            view.sizingOptions = []
            view.setFrameSize(PanelPosition.initial)
            return view
        }
        func sample(_ view: NSView, y: CGFloat) -> Data {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
            view.layoutSubtreeIfNeeded()
            let rect = NSRect(
                x: 260, y: (view.isFlipped ? y : view.bounds.height - y) - 12, width: 76, height: 24)
            let pic = view.bitmapImageRepForCachingDisplay(in: rect)!
            view.cacheDisplay(in: rect, to: pic)
            return pic.representation(using: .png, properties: [:])!
        }
        let list = host()
        let row = sample(list, y: 324)
        let summary = sample(list, y: 563)
        time.tick(3)
        m.refreshCountdown()
        expect(row != sample(list, y: 324) && summary != sample(list, y: 563), "仅倒计时刷新时，清单累计和今日时长同步变化")
        m.showStats()
        let stats = host()
        let detail = sample(stats, y: 403)
        time.tick(4)
        m.refreshCountdown()
        expect(detail != sample(stats, y: 403) && m.detail?.seconds == 7, "停留在统计面板时，任务明细随倒计时更新")
    }

    @MainActor static func testRestWindow(start: Date, dir: URL, expect: (Bool, String) -> Void) throws {
        let time = TestTime(start)
        let data = try Store(path: ":memory:")
        let m = try Journal(store: data, time: time.snapshot)
        let presenter = RestPresenter()
        let panel = presenter.panel
        // Exercise a real nonactivating panel without covering the user's workspace.
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        defer { presenter.hide() }
        m.notificationsOff = true
        m.savePrefs(Preferences(focus: 1, rest: 5))
        m.onPhase = { [weak m] _, _, _ in if let m { presenter.sync(m) } }
        m.onShowRest = { [weak m] in if let m { presenter.show(m) } }
        func card() -> RestCard? { (panel.contentView as? NSHostingView<RestCard>)?.rootView }
        func render(_ name: String) throws -> Data {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
            let host = panel.contentView!
            host.layoutSubtreeIfNeeded()
            let pic = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: pic)
            let bytes = pic.representation(using: .png, properties: [:])!
            try bytes.write(to: dir.appendingPathComponent(name + ".png"))
            return bytes
        }
        m.draft = "准备汇报"
        m.addItem()
        let task = m.items[0]
        m.begin(task)
        time.tick(12)
        m.stop()
        expect(!panel.isVisible && m.session == nil, "手动提前结束专注不弹出休息窗")
        m.begin(task)
        time.tick(59)
        m.reconcile()
        expect(!panel.isVisible && m.active(task.id), "专注结束前不会出现休息窗")
        time.tick(1)
        m.reconcile()
        guard let first = card() else {
            expect(false, "自动创建休息悬浮窗")
            return
        }
        expect(
            panel.isVisible && !panel.isKeyWindow && !panel.canBecomeKey && !panel.canBecomeMain
                && panel.level == .floating && panel.styleMask.contains(.nonactivatingPanel)
                && !panel.hidesOnDeactivate,
            "主面板未打开且系统通知禁用时，休息窗仍可置顶并保持键盘焦点不变")
        expect(
            panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]) && panel.isMovable,
            "休息窗可移动并配置为跨桌面和全屏辅助窗口")
        let screen = CGRect(x: -1600, y: 75, width: 1600, height: 920)
        let frame = CGRect(origin: RestPanel.origin(in: screen), size: RestPanel.cardSize)
        expect(screen.contains(frame) && screen.midX == frame.midX, "副屏休息窗位于可见区域上方居中")
        expect(
            try data.load().session == m.session && m.session?.running == true && m.session?.task == task.id
                && m.today.rounds == 1 && m.focusTotal(task.id) == 72, "持久化自动休息和专注记录，保留本轮待办")
        expect(first.display === m.countdown && first.display.reading.text == "05:00", "悬浮窗复用菜单栏的休息倒计时")
        let initial = try render("break-start")
        let host = panel.contentView
        time.tick(83)
        m.refreshCountdown()
        m.reconcile()
        presenter.sync(m)
        let changed = try render("break-running")
        expect(
            panel.contentView === host && initial != changed && first.display.reading.text == "03:37",
            "原窗口实时更新秒数和进度，重复检查不会多开窗口")
        func clockPixels() -> Data {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
            let view = panel.contentView!
            view.layoutSubtreeIfNeeded()
            let rect = NSRect(x: 101, y: view.isFlipped ? 37 : 66, width: 116, height: 43)
            let pic = view.bitmapImageRepForCachingDisplay(in: rect)!
            view.cacheDisplay(in: rect, to: pic)
            return pic.representation(using: .png, properties: [:])!
        }
        let digits = clockPixels()
        time.tick(1)
        m.refreshCountdown()
        expect(digits != clockPixels() && first.display.reading.text == "03:36", "同一分钟内秒数实际更新，数字没有被省略")
        first.toggle()
        time.tick(11)
        m.refreshCountdown()
        expect(panel.isVisible && m.session?.running == false && m.remaining() == 216, "悬浮窗暂停不减少剩余时间")
        _ = try render("break-paused")
        first.toggle()
        time.tick(1)
        first.dismiss()
        expect(!panel.isVisible && m.session?.running == true && m.remaining() == 215, "收起休息窗继续倒计时")
        m.pause(true)
        time.tick(10)
        m.resume()
        expect(!panel.isVisible && m.remaining() == 215, "收起后睡眠和恢复不重复弹窗")
        m.onShowRest?()
        expect(panel.isVisible && card()?.display.reading.text == "03:35", "从主面板重新显示休息窗并保留进度")
        time.tick(215)
        m.reconcile()
        m.reconcile()
        expect(
            !panel.isVisible && m.session?.phase == .rested && m.today.seconds == 72 && m.today.rounds == 1,
            "休息结束自动收窗，不计入专注，不自动开启下一轮")
        m.again()
        first.end()
        expect(m.active(task.id) && m.session?.running == true, "再来一轮关联原待办，过期窗口的操作无法中断专注")
        m.savePrefs(Preferences(focus: 1, rest: 2))
        time.tick(60)
        m.reconcile()
        expect(panel.isVisible && m.remaining() == 120, "下一轮按最新设置开始休息并再次弹窗")
        card()?.end()
        expect(!panel.isVisible && m.session == nil && m.today.rounds == 2, "结束休息立即收窗并保留专注统计")
        m.begin()
        time.tick(60)
        m.reconcile()
        expect(panel.isVisible && m.session?.task == nil, "自由专注同样自动进入休息")
        m.begin(task)
        expect(!panel.isVisible && m.active(task.id), "休息时开始新的待办立即收起悬浮窗")
        m.stop()
        let old = Session(task: task.id, phase: .ready, length: 60, accumulated: 60)
        try data.save(Snapshot(session: old, preferences: m.prefs))
        let legacy = try Journal(store: data, time: time.snapshot)
        legacy.startBreak()
        expect(
            legacy.session?.phase == .rest && legacy.remaining() == 120 && legacy.today.rounds == 3,
            "旧版等待休息的存档仍能开始休息，不重复结算")
    }

    @MainActor static func testMenuClock(start: Date, dir: URL, expect: (Bool, String) -> Void) throws {
        let time = TestTime(start)
        let data = try Store(path: ":memory:")
        let m = try Journal(store: data, time: time.snapshot)
        m.savePrefs(Preferences(focus: 45, rest: 5))
        func reading() -> CountdownReading {
            m.refreshCountdown()
            return m.countdown.reading
        }
        expect(reading().text == "45:00" && reading().statusTitle.isEmpty, "空闲时仅在面板显示设定时长")
        m.begin()
        let beginning = reading()
        expect(
            beginning.statusTitle == "45:00" && beginning.running && beginning.progress == 0,
            "专注开始时菜单栏为 45:00，进度环为空")
        let saved = try data.load().session
        time.tick(0.36)
        let delay = CountdownReading.nextRefresh(afterRemaining: m.remaining()) ?? 0
        expect(reading().text == "45:00" && abs(delay - 0.64) < 0.001, "按秒向上取整，校准下一次刷新时间")
        time.tick(0.64)
        expect(reading().statusTitle == "44:59", "跨越分钟边界时倒计时减一秒")
        time.tick(1349)
        let halfway = reading()
        expect(halfway.text == "22:30" && halfway.progress == 0.5, "延迟刷新后直接跟上计时，半程显示半圈")
        expect(try data.load().session == saved, "刷新菜单栏不会改写持久化计时状态")
        m.pause()
        let held = reading()
        time.tick(97.2)
        expect(
            !held.running && held == reading() && held.statusTitle == "22:30"
                && held.description.contains("暂停"),
            "暂停保留剩余时间和进度")
        let reopened = try Journal(store: data, time: time.snapshot)
        expect(reopened.countdown.reading == held, "重开简刻可恢复暂停的菜单栏显示")
        m.resume()
        time.tick(1349.85)
        expect(
            reading().text == "00:01" && CountdownReading.nextRefresh(afterRemaining: m.remaining()) == nil,
            "最后一秒由到点提醒接管，避免多余的刷新")
        time.tick(0.2)
        m.reconcile()
        expect(reading().phase == .rest && reading().running, "专注到点后菜单栏自动进入休息")
        expect(reading().phase == .rest && reading().statusTitle == "05:00", "休息使用独立的剩余时间")
        time.tick(300)
        m.reconcile()
        expect(reading().phase == .rested && reading().statusTitle.isEmpty, "休息结束后收起数字")
        m.stop()
        m.savePrefs(Preferences(focus: 120, rest: 5))
        m.draft = "测试任务"
        m.addItem()
        m.begin(m.items[0])
        let longest = reading()
        expect(longest.text == "120:00" && longest.running, "从待办启动时支持三位分钟数")
        m.stop()
        expect(reading().phase == nil && reading().statusTitle.isEmpty, "提前结束恢复原菜单栏图标")
        let ring = MenuIndicator.progressRing(halfway.progress, paused: false)
        expect(
            ring.isTemplate && ring.size.height == 18 && ring.tiffRepresentation != nil,
            "菜单栏原生进度环可渲染并跟随系统明暗外观")
        let pixels = NSBitmapImageRep(data: ring.tiffRepresentation!)!
        func opacity(_ x: CGFloat) -> CGFloat {
            pixels.colorAt(x: Int(x * CGFloat(pixels.pixelsWide) / ring.size.width), y: pixels.pixelsHigh / 2)?
                .alphaComponent ?? 0
        }
        expect(
            opacity(1) > 0.15 && opacity(1) < 0.42 && opacity(17) > 0.9 && opacity(9) < 0.05,
            "半程时右侧进度高亮、左侧为半透明底环、中央留空")
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(status) }
        guard let button = status.button else {
            expect(false, "创建原生菜单栏按钮")
            return
        }
        func render(_ frame: CountdownReading, _ name: String) throws -> CGFloat {
            MenuIndicator.apply(frame, to: status)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
            button.layoutSubtreeIfNeeded()
            let bounds = button.bounds
            if let pic = button.bitmapImageRepForCachingDisplay(in: bounds) {
                button.cacheDisplay(in: bounds, to: pic)
                try pic.representation(using: .png, properties: [:])?.write(
                    to: dir.appendingPathComponent("menu-" + name + ".png"))
            }
            return bounds.width
        }
        let normalWidth = try render(beginning, "start")
        expect(
            button.title == "45:00" && button.imagePosition == .imageLeading && normalWidth > 55,
            "菜单栏真实按钮在左侧显示进度环并展开时间")
        let halfWidth = try render(halfway, "half")
        let pauseWidth = try render(held, "paused")
        expect(halfWidth == normalWidth && pauseWidth == normalWidth, "数字变化与暂停不会挤动其他菜单栏图标")
        let wide = try render(longest, "long")
        expect(wide > normalWidth && button.title == "120:00", "较长专注自动扩展菜单栏按钮")
        let idle = try render(reading(), "idle")
        expect(
            button.title.isEmpty && idle < normalWidth && button.imagePosition == .imageOnly, "结束时菜单栏按钮缩回单图标宽度")
        let live = try Journal(store: Store(path: ":memory:"))
        live.savePrefs(Preferences(focus: 45, rest: 5))
        let indicator = MenuIndicator(item: status)
        live.onPhase = { [weak live] _, _, _ in
            if let live { indicator.update(live) }
        }
        live.begin()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.15))
        expect(
            indicator.refreshing && button.title == "44:59" && button.title == live.countdown.reading.text,
            "未创建主面板时，真实计时器按秒更新菜单栏并共享同一读数")
        live.pause()
        let frozen = button.title
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.05))
        expect(!indicator.refreshing && button.title == frozen, "暂停后停止刷新，过期回调不再修改时间")
        live.resume()
        expect(indicator.refreshing && button.title == frozen, "继续时从暂停的秒数重新计时")
        live.stop()
        expect(!indicator.refreshing && button.title.isEmpty, "提前结束后无显示定时器常驻")
    }
}
