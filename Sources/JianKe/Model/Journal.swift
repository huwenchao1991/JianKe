import Combine
import Foundation

struct Moment {
    let wall: Date
    let seconds: Double
    private static let origin = SuspendingClock.now
    static func now() -> Moment {
        let duration = origin.duration(to: .now).components
        return Moment(wall: Date(), seconds: Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
    }
}

@MainActor
final class Journal: ObservableObject {
    let store: Store
    let countdown = CountdownDisplay()
    @Published private(set) var items: [TaskItem]
    @Published private(set) var state: Snapshot
    @Published private var savedToday: Report
    @Published private var savedDetail: Report?
    private var totals: [String: Double]
    @Published private(set) var selectedID: String?
    @Published var warning: String?
    @Published var notificationsOff = false
    @Published var collapsed = Set<String>()
    @Published var showDone = false
    @Published var showSettings = false
    @Published var draft = ""
    @Published var editing: String?
    @Published var editText = ""
    var onConfirmDelete: ((_ title: String, _ message: String, _ confirm: @escaping () -> Void) -> Void)?
    private var anchor: Double?
    var onPhase: ((_ session: Session?, _ remaining: Double, _ expired: Bool) -> Void)?
    var onQuit: (() -> Void)?
    var onHide: (() -> Void)?
    var onShowRest: (() -> Void)?
    var time: () -> Moment
    var session: Session? { state.session }
    var prefs: Preferences { state.preferences }
    var focusID: String? { session?.phase == .focus ? session?.task : selectedID }
    var selectedItem: TaskItem? {
        guard let id = focusID else { return nil }
        return items.first { $0.id == id && !$0.done }
    }
    var today: Report { includingLive(savedToday) }
    var detail: Report? { savedDetail.map(includingLive) }
    var viewingStats: Bool { savedDetail != nil }
    var currentTitle: String {
        if let key = session?.task { return items.first { $0.id == key }?.title ?? "专注任务" }
        return "自由专注"
    }
    init(store: Store, time: @escaping () -> Moment = Moment.now) throws {
        self.time = time
        self.store = store
        let now = time()
        items = try store.items()
        totals = try store.focusTotals()
        savedToday = try store.report(Period(.day, at: now.wall))
        var snap = try store.load()
        let interrupted = snap.session?.running == true
        if interrupted {
            snap.session?.start = nil
            try store.save(snap)
        }
        state = snap
        refreshCountdown()
        if interrupted { warning = "上次计时意外中断，已保留暂停前的记录。请手动继续。" }
    }
    private func spent(_ x: Moment) -> Double {
        guard let s = session, let anchor, s.running else { return 0 }
        return max(0, min(s.length - s.accumulated, x.seconds - anchor))
    }
    func remaining(_ x: Moment? = nil) -> Double {
        guard let s = session else { return Double(prefs.focus * 60) }
        return max(0, s.length - s.accumulated - spent(x ?? time()))
    }
    @discardableResult func refreshCountdown() -> Double {
        let seconds = remaining()
        countdown.update(session: session, remaining: seconds)
        return seconds
    }
    func active(_ key: String) -> Bool { session?.task == key && session?.phase == .focus }
    // The live segment is still uncommitted. Never add it to the cached reports.
    func focusTotal(_ id: String) -> Double {
        let live = session?.phase == .focus && (session?.task ?? "") == id
        return totals[id, default: 0] + (live ? spent(time()) : 0)
    }
    private func includingLive(_ base: Report) -> Report {
        guard let s = session, s.phase == .focus, let start = s.start else { return base }
        var result = base
        result.include(s.task ?? "", currentTitle, start: start, end: start.addingTimeInterval(spent(time())))
        return result
    }
    private func errorMessage(_ error: Error) { warning = error.localizedDescription }
    func refresh() {
        let now = time()
        do {
            savedToday = try store.report(Period(.day, at: now.wall))
            if let visible = savedDetail {
                savedDetail =
                    visible.period == savedToday.period ? savedToday : try store.report(visible.period)
            }
        } catch { errorMessage(error) }
    }
    func showStats(_ period: Period? = nil) {
        showSettings = false
        savedDetail = Report(period ?? Period(.day, at: time().wall))
        refresh()
    }
    func home() {
        savedDetail = nil
        showSettings = false
        refresh()
    }
    private func updateList(_ fn: () throws -> Void) -> Bool {
        do {
            try fn()
            items = try store.items()
            if let selectedID, !items.contains(where: { $0.id == selectedID && !$0.done }) {
                self.selectedID = nil
            }
            refresh()
            return true
        } catch {
            errorMessage(error)
            return false
        }
    }
    func addItem() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if updateList({ try store.add(text, now: time().wall) }) {
            draft = ""
            showDone = false
        }
    }
    func toggleBranch(_ id: String) {
        if !collapsed.insert(id).inserted { collapsed.remove(id) }
    }
    func move(_ source: String, to target: Placement) {
        guard TaskTree(items).valid(source, to: target) else { return }
        if updateList({ try store.move(source, to: target) }) {
            if let key = target.parent { collapsed.remove(key) }
        }
    }
    func edit(_ item: TaskItem) {
        editing = item.id
        editText = item.title
    }
    func saveEdit() {
        let text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let editing, !text.isEmpty else { return }
        if updateList({ try store.rename(editing, text) }) { self.editing = nil }
    }
    func requestDeletion(_ item: TaskItem) {
        guard let current = items.first(where: { $0.id == item.id }) else { return }
        let name = current.title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let title = String(name.prefix(60)) + (name.count > 60 ? "…" : "")
        let children = items.filter { $0.parent == current.id }.count
        var message = ""
        if children > 0 { message += "这项待办的 \(children) 个直接子任务会保留并上移一级。" }
        if let session, session.task == current.id, session.phase.ticking {
            message += session.phase == .focus ? "本轮专注将结束，已专注的时间会计入统计。" : "本轮休息将结束。"
        }
        message += "历史统计会保留。"
        onConfirmDelete?("删除“\(title)”吗？", message) { [weak self] in
            guard let self, let target = self.items.first(where: { $0.id == current.id }) else { return }
            self.applyChange(target, delete: true)
        }
    }
    func change(_ item: TaskItem) { applyChange(item, delete: false) }
    private func applyChange(_ item: TaskItem, delete: Bool) {
        reconcile()
        let now = time()
        if session?.task == item.id {
            if active(item.id) || delete {
                guard
                    transition(
                        nil, now: now, extra: { try self.store.mark(item, now: now.wall, delete: delete) })
                else { return }
                _ = updateList({})
            } else {
                _ = updateList({ try store.mark(item, now: now.wall, delete: delete) })
            }
        } else {
            _ = updateList({ try store.mark(item, now: now.wall, delete: delete) })
        }
        if editing == item.id { editing = nil }
    }
    func savePrefs(_ preferences: Preferences) {
        var snapshot = state
        snapshot.preferences = preferences
        do {
            try store.save(snapshot)
            state = snapshot
            refreshCountdown()
            showSettings = false
        } catch { errorMessage(error) }
    }
    // Commit a segment, optional natural completion and new timer atomically.
    @discardableResult private func transition(
        _ next: Session?, now: Moment, expired: Bool = false, extra: () throws -> Void = {}
    ) -> Bool {
        let before = session
        let span = spent(now)
        var recorded = 0.0
        var updated = state
        updated.session = next
        do {
            try store.transaction {
                if let old = before, old.phase == .focus, let start = old.start {
                    let end = start.addingTimeInterval(span)
                    recorded = try store.record(old.task, start: start, end: end)
                    if expired { try store.finish(old, at: end) }
                }
                try extra()
                try store.save(updated)
            }
        } catch {
            errorMessage(error)
            return false
        }
        if recorded > 0 { totals[before?.task ?? "", default: 0] += recorded }
        anchor = next?.running == true ? now.seconds : nil
        state = updated
        let seconds = refreshCountdown()
        // Switching the task keeps the original deadline and its scheduled notification.
        if before?.running != true || next?.running != true || before?.id != next?.id {
            onPhase?(next, seconds, expired)
        }
        refresh()
        return true
    }
    func chooseTask(_ task: TaskItem?) {
        reconcile()
        if let task, !items.contains(where: { $0.id == task.id && !$0.done }) { return }
        if session == nil { selectedID = task?.id } else { retarget(task?.id, resumePaused: false) }
    }
    private func retarget(_ key: String?, resumePaused: Bool) {
        guard var s = session, s.phase == .focus else { return }
        let run = s.running || resumePaused
        guard s.task != key || run != s.running else { return }
        let now = time()
        guard remaining(now) > 0 else {
            reconcile()
            return
        }
        if run && !s.running { warning = nil }
        s.accumulated += spent(now)
        s.task = key
        s.start = run ? now.wall : nil
        transition(s, now: now)
    }
    func begin() { begin(selectedItem) }
    func begin(_ task: TaskItem?) {
        reconcile()
        if let task, !items.contains(where: { $0.id == task.id && !$0.done }) { return }
        if session?.phase == .focus {
            retarget(task?.id, resumePaused: true)
            return
        }
        let now = time()
        let s = Session(task: task?.id, phase: .focus, length: Double(prefs.focus * 60), start: now.wall)
        if transition(s, now: now) { selectedID = nil }
    }
    // Previous versions could quit while waiting for a manual break.
    func startBreak() {
        guard let s = session, s.phase == .ready else { return }
        startRest(after: s, at: time())
    }
    private func startRest(after focus: Session, at now: Moment) {
        let rest = Session(task: focus.task, phase: .rest, length: Double(prefs.rest * 60), start: now.wall)
        // Persist the completed round and the new rest in one transaction.
        transition(rest, now: now, expired: focus.phase == .focus)
    }
    func again() {
        let task = items.first { $0.id == session?.task && !$0.done }
        begin(task)
    }
    func pause(_ sleep: Bool = false) {
        reconcile()
        guard var s = session, s.running else { return }
        let now = time()
        if remaining(now) <= 0 {
            reconcile()
            return
        }
        s.accumulated += spent(now)
        s.start = nil
        if transition(s, now: now), sleep { warning = "电脑睡眠时已暂停计时，点击继续即可恢复。" }
    }
    func resume() {
        guard var s = session, s.phase.ticking && !s.running else { return }
        let now = time()
        s.start = now.wall
        warning = nil
        transition(s, now: now)
    }
    func stop() {
        reconcile()
        transition(nil, now: time())
    }
    func reconcile() {
        let now = time()
        guard let s = session, s.running, remaining(now) <= 0 else { return }
        if s.phase == .focus {
            startRest(after: s, at: now)
            return
        }
        var done = s
        done.phase = .rested
        done.start = nil
        done.accumulated = s.length
        transition(done, now: now, expired: true)
    }
}
