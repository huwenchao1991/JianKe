import AppKit
import SwiftUI
import UserNotifications

final class Panel: NSWindow {
    override var canBecomeKey: Bool { true }
    static let originKey = "panel.origin.v1"
    static let sizeKey = "panel.size.v1"

    override var canBecomeMain: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private var model: Journal!
    private var status: NSStatusItem!
    private var panel: Panel?
    private let restWindow = RestPresenter()
    private var alarm: Timer?
    private var menuIndicator: MenuIndicator!
    private var sequence = 0
    private var lastRequest: String?
    private var denied = false
    private var didQuit = false
    private var trayMenu: NSMenu?
    private let center = UNUserNotificationCenter.current()
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            #if JK_FIXTURE
                let testStore = try Store(path: ":memory:")
                for name in ["校对文字", "整理照片", "挑选封面", "发布文章"] { try testStore.add(name) }
                if CommandLine.arguments.contains("--verify-rest") {
                    let almostDone = Session(task: nil, phase: .focus, length: 60, accumulated: 58)
                    try testStore.save(
                        Snapshot(session: almostDone, preferences: Preferences(focus: 1, rest: 1)))
                }
                model = try Journal(store: testStore)
                if model.session == nil { model.savePrefs(Preferences(focus: 45, rest: 5)) }
            #else
                model = try Journal(store: Store.local())
            #endif
        } catch {
            let alert = NSAlert()
            alert.messageText = "简刻无法打开本地数据"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        menuIndicator = MenuIndicator(item: status)
        if let button = status.button {
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        installMenus()
        center.delegate = self
        center.removeAllPendingNotificationRequests()
        model.onHide = { [weak self] in self?.hide() }
        model.onShowRest = { [weak self] in
            guard let self else { return }
            self.restWindow.show(self.model)
        }
        model.onQuit = { [weak self] in self?.requestQuit() }
        model.onConfirmDelete = { [weak self] title, message, confirm in
            guard let panel = self?.panel, panel.isVisible, panel.attachedSheet == nil else { return }
            let ask = NSAlert()
            ask.messageText = title
            ask.informativeText = message
            let remove = ask.addButton(withTitle: "删除")
            remove.hasDestructiveAction = true
            remove.keyEquivalent = ""
            ask.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
            ask.window.defaultButtonCell = nil
            ask.beginSheetModal(for: panel) { response in
                if response == .alertFirstButtonReturn { confirm() }
            }
        }
        model.onPhase = { [weak self] session, seconds, expired in
            guard let self else { return }
            self.schedule(session, seconds: seconds, expired: expired)
            self.restWindow.sync(self.model)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(sleepNow), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(calendarChanged), name: .NSCalendarDayChanged, object: nil)
        nc.addObserver(
            self, selector: #selector(calendarChanged), name: .NSSystemTimeZoneDidChange, object: nil)
        updateIcon()
        #if JK_FIXTURE
            if CommandLine.arguments.contains("--verify-rest") {
                verifyRestAlarm()
                return
            }
        #endif
        DispatchQueue.main.async { self.show() }
    }
    #if JK_FIXTURE
        // Run the actual alarm, AppKit window and status item with no main window or user data.
        private func verifyRestAlarm() {
            let window = restWindow.panel
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            model.resume()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { [self] in
                let reading = model.countdown.reading
                guard panel == nil, window.isVisible, !window.isKeyWindow, reading.phase == .rest,
                    (55...59).contains(reading.seconds), reading.text == status.button?.title,
                    model.today.rounds == 1
                else {
                    print("FAIL automatic break")
                    exit(1)
                }
                print(
                    "PASS automatic break, main window absent, floating window visible, shared countdown \(reading.text)"
                )
                fflush(stdout)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 64) { [self] in
                guard !window.isVisible, model.session?.phase == .rested, model.today.rounds == 1,
                    !menuIndicator.refreshing
                else {
                    print("FAIL automatic dismissal")
                    exit(1)
                }
                print("PASS real one-minute break completed, window dismissed, refresh stopped")
                NSApp.terminate(nil)
            }
        }
    #endif
    private func installMenus() {
        let bar = NSMenu()
        let appMenu = NSMenu(title: "简刻")
        appMenu.addItem(withTitle: "退出简刻", action: #selector(requestQuit), keyEquivalent: "q").target = self
        let appItem = NSMenuItem()
        bar.addItem(appItem)
        appItem.submenu = appMenu
        let edit = NSMenu(title: "编辑")
        let commands = [
            ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
            ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
        ]
        for (text, command, key) in commands {
            edit.addItem(withTitle: text, action: NSSelectorFromString(command), keyEquivalent: key)
        }
        let editItem = NSMenuItem()
        bar.addItem(editItem)
        editItem.submenu = edit
        NSApp.mainMenu = bar
    }
    @objc private func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true
        {
            let menu = NSMenu()
            menu.addItem(withTitle: "打开简刻", action: #selector(show), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "退出简刻", action: #selector(requestQuit), keyEquivalent: "q").target = self
            trayMenu = menu
            if let b = status.button {
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 3), in: b)
            }
            trayMenu = nil
            return
        }
        if panel?.isVisible == true { hide() } else { show() }
    }
    func windowDidMove(_ notification: Notification) {
        guard let window = notification.object as? Panel, window.isVisible, !window.inLiveResize else { return }
        saveFrame(window)
    }
    func windowWillResize(_ sender: NSWindow, to proposed: NSSize) -> NSSize {
        let minimum = PanelPosition.minimum
        let visible = sender.screen?.visibleFrame.size ?? minimum
        return NSSize(
            width: max(min(minimum.width, visible.width), proposed.width),
            height: max(min(minimum.height, visible.height), proposed.height))
    }
    func windowDidEndLiveResize(_ notification: Notification) {
        if let window = notification.object as? Panel { saveFrame(window) }
    }
    private func saveFrame(_ window: Panel) {
        let defaults = UserDefaults.standard
        defaults.set(NSStringFromPoint(window.frame.origin), forKey: Panel.originKey)
        defaults.set(NSStringFromSize(window.frame.size), forKey: Panel.sizeKey)
    }
    @objc private func show() {
        guard model != nil else { return }
        model.reconcile()
        model.refresh()
        Task { [weak self] in await self?.checkPermission() }
        let buttonWindow = status.button?.window
        let saved = UserDefaults.standard.string(forKey: Panel.originKey).map(NSPointFromString)
        let size =
            UserDefaults.standard.string(forKey: Panel.sizeKey).map(NSSizeFromString) ?? PanelPosition.initial
        let prior = saved.flatMap { point in
            PanelPosition.preferredScreen(
                for: NSRect(origin: point, size: size), in: NSScreen.screens.map(\.visibleFrame))
        }
        let area =
            prior ?? buttonWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let centerX = buttonWindow?.frame.midX ?? area.midX
        let x = (area.minX...area.maxX).contains(centerX) ? centerX : area.midX
        let fallback = CGPoint(
            x: round(min(max(x - size.width / 2, area.minX + 8), area.maxX - size.width - 8)),
            y: area.maxY - size.height - 7)
        let rect = PanelPosition.fit(
            origin: prior != nil ? (saved ?? fallback) : fallback, area: area, size: size)
        if panel == nil {
            let w = Panel(
                contentRect: rect, styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
            w.backgroundColor = .clear
            w.isOpaque = false
            w.hasShadow = true
            w.isReleasedWhenClosed = false
            w.hidesOnDeactivate = false
            w.level = .normal
            w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            w.title = "简刻"
            w.delegate = self
            w.isMovable = true
            panel = w
        }
        guard let window = panel else { return }
        if !(window.contentView is NSHostingView<MainView>) {
            let host = NSHostingView(rootView: MainView(model: model))
            host.sizingOptions = []
            window.contentView = host
        }
        window.contentMinSize = NSSize(
            width: min(PanelPosition.minimum.width, area.width),
            height: min(PanelPosition.minimum.height, area.height))
        window.setFrame(rect, display: true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    private func hide() {
        if let panel, let sheet = panel.attachedSheet {
            panel.endSheet(sheet, returnCode: .cancel)
        }
        if let panel, panel.isVisible { saveFrame(panel) }
        panel?.orderOut(nil)
        panel?.contentView = nil
    }
    func applicationDidResignActive(_ notification: Notification) {
        #if !JK_FIXTURE
            if trayMenu == nil && !didQuit && model != nil { hide() }
        #endif
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }
    @objc private func requestQuit() { NSApp.terminate(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model != nil else { return .terminateNow }
        if model.session?.running == true {
            let ask = NSAlert()
            ask.messageText = "暂停计时并退出简刻？"
            ask.informativeText = "本轮进度会保存。退出后不会提醒，重新打开可继续计时。"
            ask.addButton(withTitle: "暂停并退出")
            ask.addButton(withTitle: "取消")
            guard ask.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            model.pause()
            if model.session?.running == true { return .terminateCancel }
        }
        didQuit = true
        restWindow.hide()
        alarm?.invalidate()
        menuIndicator.stop()
        center.removeAllPendingNotificationRequests()
        return .terminateNow
    }
    @objc private func sleepNow() { model.pause(true) }
    @objc private func wake() {
        model.reconcile()
        model.refresh()
        updateIcon()
    }
    @objc private func calendarChanged() {
        if model.detail != nil {
            model.showStats(Period(model.detail!.period.unit, at: Date()))
        } else {
            model.refresh()
        }
    }
    private func updateIcon() {
        guard !didQuit else { return }
        menuIndicator.update(model)
    }
    private func checkPermission() async {
        let settings = await center.notificationSettings()
        if didQuit { return }
        let previous = denied
        denied = settings.authorizationStatus == .denied
        model.notificationsOff = denied
        if previous && !denied, let s = model.session, s.running {
            schedule(s, seconds: model.remaining(), expired: false)
        }
    }
    private func schedule(_ session: Session?, seconds: Double, expired: Bool) {
        sequence += 1
        let generation = sequence
        alarm?.invalidate()
        alarm = nil
        updateIcon()
        if !expired, let old = lastRequest {
            center.removePendingNotificationRequests(withIdentifiers: [old])
            center.removeDeliveredNotifications(withIdentifiers: [old])
        }
        guard let s = session, s.running else { return }
        installAlarm(after: seconds, generation: generation)
        #if !JK_FIXTURE
            let requestID = "jianke-" + UUID().uuidString
            lastRequest = requestID
            Task { [weak self] in
                guard let self else { return }
                do {
                    let settings = await center.notificationSettings()
                    guard self.sequence == generation, !self.didQuit else { return }
                    if settings.authorizationStatus == .notDetermined {
                        _ = try await center.requestAuthorization(options: [.alert, .sound])
                    }
                    let current = await center.notificationSettings()
                    guard self.sequence == generation, !self.didQuit else { return }
                    self.denied = current.authorizationStatus == .denied
                    self.model.notificationsOff = self.denied
                    guard !self.denied else { return }
                    let body = UNMutableNotificationContent()
                    body.title = s.phase == .focus ? "专注完成，休息一下" : "休息结束"
                    body.body = s.phase == .focus ? "起身活动一下，放松双眼。" : "准备好了就开始下一轮专注。"
                    body.sound = .default
                    let remaining = self.model.remaining()
                    let trigger = UNTimeIntervalNotificationTrigger(
                        timeInterval: max(0.1, remaining), repeats: false)
                    try await center.add(
                        UNNotificationRequest(identifier: requestID, content: body, trigger: trigger))
                    if self.lastRequest != requestID || self.didQuit
                        || (self.sequence != generation && self.model.session?.phase.ticking != false)
                    {
                        self.center.removePendingNotificationRequests(withIdentifiers: [requestID])
                    }
                } catch {
                    if self.sequence == generation { self.model.notificationsOff = true }
                }
            }
        #endif
    }
    private func installAlarm(after seconds: Double, generation: Int) {
        let t = Timer(timeInterval: max(0.05, seconds), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.sequence == generation else { return }
                self.model.reconcile()
                if self.sequence == generation, self.model.session?.running == true {
                    let left = self.model.remaining()
                    self.installAlarm(after: left <= 0 ? 10 : left, generation: generation)
                }
            }
        }
        alarm = t
        RunLoop.main.add(t, forMode: .common)
    }
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        handler([.banner, .sound])
    }
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        DispatchQueue.main.async { [weak self] in
            if let self, self.model != nil {
                self.model.home()
                self.show()
            }
            completionHandler()
        }
    }
}
@main
enum JianKeApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        #if JK_FIXTURE
            app.setActivationPolicy(CommandLine.arguments.contains("--verify-rest") ? .accessory : .regular)
        #else
            if !Installation.isInstalled(Bundle.main.bundleURL) {
                app.setActivationPolicy(.regular)
                let installer = InstallerDelegate()
                app.delegate = installer
                withExtendedLifetime(installer) { app.run() }
                return
            }
            app.setActivationPolicy(.accessory)
        #endif
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
