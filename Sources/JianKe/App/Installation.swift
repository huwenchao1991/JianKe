import AppKit
import Security

// The installer runs before the task store, menu bar item or alarms are created.
struct Installation {
    static let application = URL(fileURLWithPath: "/Applications/简刻.app")
    static let identifier = "local.hu.JianKe"

    static func isInstalled(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let personal = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        return [application.deletingLastPathComponent(), personal].contains {
            path.hasPrefix($0.resolvingSymlinksInPath().path + "/")
        }
    }

    enum Action: Equatable {
        case copy
        case update(Int)
        case open
    }
    enum Failure: LocalizedError {
        case invalid, occupied, changed
        var errorDescription: String? {
            switch self {
            case .invalid: return "简刻的安装文件不完整或签名无效，请重新打开原始安装包。"
            case .occupied: return "目标位置已有同名文件，无法确认它是简刻。请先在访达中检查。"
            case .changed: return "目标应用已发生变化，请重新打开安装包。"
            }
        }
    }

    let source: URL
    let destination: URL

    private func build(at url: URL) throws -> Int {
        let info = url.appendingPathComponent("Contents/Info.plist")
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: 0)
        guard let data = try? Data(contentsOf: info),
            let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            dict["CFBundleIdentifier"] as? String == Self.identifier,
            dict["CFBundleExecutable"] as? String == "JianKe",
            let version = dict["CFBundleVersion"] as? String, let number = Int(version),
            SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess,
            let code, SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
        else { throw Failure.invalid }
        return number
    }

    func action() throws -> Action {
        let incoming = try build(at: source)
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: destination.path) } catch CocoaError
            .fileReadNoSuchFile
        { return .copy }
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
            let current = try? build(at: destination)
        else { throw Failure.occupied }
        return current >= incoming ? .open : .update(current)
    }

    func install(_ approved: Action) throws {
        guard approved != .open else { return }
        let fm = FileManager.default
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".JianKe-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(
            at: temporary, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temporary) }
        let staged = temporary.appendingPathComponent(destination.lastPathComponent)
        try fm.copyItem(at: source, to: staged)
        guard try build(at: staged) == build(at: source), try action() == approved
        else { throw Failure.changed }
        // Exclusive rename for a fresh install, atomic swap for an approved update.
        let flags = approved == .copy ? RENAME_EXCL : RENAME_SWAP
        guard renamex_np(staged.path, destination.path, UInt32(flags)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}

@MainActor
final class InstallerDelegate: NSObject, NSApplicationDelegate {
    private let job = Installation(source: Bundle.main.bundleURL, destination: Installation.application)

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { self.start() }
    }

    private func start() {
        NSApp.activate(ignoringOtherApps: true)
        do {
            let action = try job.action()
            let dialog = NSAlert()
            dialog.alertStyle = .informational
            switch action {
            case .copy:
                dialog.messageText = "将“简刻”复制到“应用程序”吗？"
                dialog.informativeText = "复制完成后会自动打开简刻。已有的待办和专注记录都会保留。"
                dialog.addButton(withTitle: "复制到应用程序")
            case .update:
                dialog.messageText = "更新“应用程序”中的简刻吗？"
                dialog.informativeText = "将替换旧版并打开新版。已有的待办和专注记录都会保留。"
                dialog.addButton(withTitle: "更新并打开")
            case .open:
                dialog.messageText = "简刻已安装在“应用程序”中"
                dialog.informativeText = "已安装的版本与安装包相同或更新，可以直接打开。"
                dialog.addButton(withTitle: "打开已安装的简刻")
            }
            dialog.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
            guard dialog.runModal() == .alertFirstButtonReturn else {
                NSApp.terminate(nil)
                return
            }
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: Installation.identifier)
                .filter {
                    $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
                }
            if let running = others.first {
                if action == .open, running.bundleURL?.path == job.destination.path {
                    running.activate(options: [.activateAllWindows])
                    NSApp.terminate(nil)
                } else {
                    finish("请先退出正在运行的简刻", "右键点击菜单栏的简刻图标，选择“退出简刻”，再打开安装包。")
                }
                return
            }
            try job.install(action)
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            config.activates = true
            NSWorkspace.shared.openApplication(at: job.destination, configuration: config) { _, error in
                DispatchQueue.main.async {
                    if let error {
                        self.finish("请从“应用程序”打开简刻", error.localizedDescription)
                    } else {
                        NSApp.terminate(nil)
                    }
                }
            }
        } catch {
            finish("未能安装简刻", error.localizedDescription + "\n\n如果没有写入权限，请将简刻图标拖到“应用程序”文件夹，按访达提示操作。")
        }
    }

    private func finish(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "好")
        alert.runModal()
        NSApp.terminate(nil)
    }
}
