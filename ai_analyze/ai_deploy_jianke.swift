import AppKit
import SQLite3

// Local release helper. Only update the signed app when no timer is in progress.
@main
struct DeployJianKe {
    static func idle() -> Bool {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/JianKe/jianke.sqlite3").path
        var db: OpaquePointer?
        var stmt: OpaquePointer?
        defer {
            sqlite3_finalize(stmt)
            sqlite3_close(db)
        }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
            sqlite3_prepare_v2(
                db, "SELECT json_extract(content,'$.session.phase') IS NULL FROM state WHERE id=1", -1, &stmt,
                nil) == SQLITE_OK,
            sqlite3_step(stmt) == SQLITE_ROW
        else { return false }
        return sqlite3_column_int(stmt, 0) == 1
    }
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 2 else { throw Installation.Failure.invalid }
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let job = Installation(source: source, destination: Installation.application)
        let action = try job.action()
        guard case .update = action, idle() else {
            print("Skipped. Check installed version and timer.")
            exit(1)
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: Installation.identifier)
        guard running.count <= 1 else { throw Installation.Failure.occupied }
        if let app = running.first {
            guard app.bundleURL?.path == job.destination.path, app.terminate() else {
                throw Installation.Failure.occupied
            }
            let until = Date(timeIntervalSinceNow: 4)
            while !app.isTerminated && Date() < until {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            guard app.isTerminated else {
                print("App still running. Update skipped.")
                exit(1)
            }
        }
        guard idle(),
            NSRunningApplication.runningApplications(withBundleIdentifier: Installation.identifier).isEmpty
        else { throw Installation.Failure.changed }
        try job.install(action)
        guard try job.action() == .open else { throw Installation.Failure.changed }
        print("Updated \(job.destination.path)")
    }
}
