import Foundation
import SQLite3

struct StoreError: LocalizedError {
    var message: String
    var errorDescription: String? { "无法保存或读取本地记录。\(message)" }
}
private enum Value {
    case string(String)
    case num(Double)
    case null
    static func date(_ date: Date) -> Value { .num(date.timeIntervalSince1970) }
}
private func string(_ row: OpaquePointer, _ index: Int32) -> String {
    guard let raw = sqlite3_column_text(row, index) else { return "" }
    return String(cString: raw)
}
private func date(_ row: OpaquePointer, _ index: Int32) -> Date {
    Date(timeIntervalSince1970: sqlite3_column_double(row, index))
}

final class Store {
    private var db: OpaquePointer?
    private var error: StoreError { StoreError(message: String(cString: sqlite3_errmsg(db))) }
    static func local() throws -> Store {
        let parent = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = parent.appendingPathComponent("JianKe", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try Store(path: dir.appendingPathComponent("jianke.sqlite3").path)
    }
    init(path: String) throws {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            throw error
        }
        sqlite3_busy_timeout(db, 1500)
        var version: Int32 = 0
        try run("PRAGMA user_version") { version = sqlite3_column_int($0, 0) }
        guard version <= 2 else { throw StoreError(message: "请使用更新版本的简刻。") }
        let migration =
            version < 2
            ? """
            ALTER TABLE tasks ADD COLUMN parent TEXT REFERENCES tasks(id);
            ALTER TABLE tasks ADD COLUMN rank INTEGER NOT NULL DEFAULT 0;
            WITH ordering AS MATERIALIZED (
                SELECT id,ROW_NUMBER() OVER (ORDER BY created DESC,rowid DESC) AS pos FROM tasks
            ) UPDATE tasks SET rank=(SELECT pos FROM ordering WHERE ordering.id=tasks.id);
            CREATE INDEX IF NOT EXISTS sibling_order ON tasks(parent,rank) WHERE deleted IS NULL;
            PRAGMA user_version=2;
            """ : ""
        let sql = """
            PRAGMA foreign_keys=ON;
            BEGIN;
            CREATE TABLE IF NOT EXISTS tasks(id TEXT PRIMARY KEY,title TEXT NOT NULL,created REAL NOT NULL,completed REAL,deleted REAL);
            CREATE INDEX IF NOT EXISTS completed_on ON tasks(completed);
            CREATE INDEX IF NOT EXISTS list ON tasks(deleted,completed,created);
            CREATE TABLE IF NOT EXISTS spans(task TEXT REFERENCES tasks(id),started REAL NOT NULL,ended REAL NOT NULL CHECK(ended>started));
            CREATE INDEX IF NOT EXISTS end_time ON spans(ended);
            CREATE TABLE IF NOT EXISTS rounds(id TEXT PRIMARY KEY,task TEXT REFERENCES tasks(id),ended REAL NOT NULL);
            CREATE INDEX IF NOT EXISTS round_end ON rounds(ended);
            CREATE TABLE IF NOT EXISTS state(id INTEGER PRIMARY KEY CHECK(id=1),content TEXT NOT NULL);
            \(migration)
            COMMIT;
            """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error }
    }
    deinit { sqlite3_close(db) }
    private func run(_ sql: String, _ values: [Value] = [], row: ((OpaquePointer) -> Void)? = nil) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error }
        defer { sqlite3_finalize(stmt) }
        for (i, v) in values.enumerated() {
            let k = Int32(i + 1)
            let result: Int32
            switch v {
            case .string(let text):
                result = sqlite3_bind_text(
                    stmt, k, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .num(let n): result = sqlite3_bind_double(stmt, k, n)
            case .null: result = sqlite3_bind_null(stmt, k)
            }
            guard result == SQLITE_OK else { throw error }
        }
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return }
            guard rc == SQLITE_ROW else { throw error }
            row?(stmt)
        }
    }
    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try body()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }
    func load() throws -> Snapshot {
        var text: String?
        try run("SELECT content FROM state WHERE id=1") { text = string($0, 0) }
        guard let text else { return Snapshot() }
        return try JSONDecoder().decode(Snapshot.self, from: Data(text.utf8))
    }
    func save(_ state: Snapshot) throws {
        let json = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
        try run("INSERT OR REPLACE INTO state(id,content) VALUES(1,?)", [.string(json)])
    }
    func items() throws -> [TaskItem] {
        var result = [TaskItem]()
        try run(
            "SELECT id,title,completed,parent,rank FROM tasks WHERE deleted IS NULL ORDER BY rank,created DESC,rowid DESC"
        ) { r in
            let when = sqlite3_column_type(r, 2) == SQLITE_NULL ? nil : date(r, 2)
            let parent = sqlite3_column_type(r, 3) == SQLITE_NULL ? nil : string(r, 3)
            result.append(
                TaskItem(
                    id: string(r, 0), title: string(r, 1), completed: when, parent: parent,
                    rank: Int(sqlite3_column_int64(r, 4))))
        }
        return result
    }
    func add(_ title: String, id: String = UUID().uuidString, now: Date = Date()) throws {
        try run(
            """
            INSERT INTO tasks(id,title,created,rank)
            VALUES(?,?,?,(SELECT IFNULL(MIN(rank),1)-1 FROM tasks WHERE parent IS NULL AND deleted IS NULL))
            """, [.string(id), .string(title), .date(now)])
    }
    // All changes to a sibling list are committed together with the parent change.
    private func reorder(_ siblings: [TaskItem], parent: String?) throws {
        for (rank, task) in siblings.enumerated() where task.parent != parent || task.rank != rank {
            try run(
                "UPDATE tasks SET parent=?,rank=? WHERE id=? AND deleted IS NULL",
                [parent.map(Value.string) ?? .null, .num(Double(rank)), .string(task.id)])
        }
    }
    func move(_ source: String, to target: Placement) throws {
        try transaction {
            let tree = TaskTree(try items())
            guard let item = tree.byID[source], tree.valid(source, to: target) else {
                throw StoreError(message: "无法把任务放入自身或它的子任务。")
            }
            var siblings = tree.children[target.parent, default: []].filter { $0.id != source }
            let index = target.before.flatMap { key in siblings.firstIndex { $0.id == key } } ?? siblings.count
            siblings.insert(item, at: index)
            try reorder(siblings, parent: target.parent)
        }
    }
    func rename(_ id: String, _ title: String) throws {
        try run("UPDATE tasks SET title=? WHERE id=?", [.string(title), .string(id)])
    }
    func mark(_ item: TaskItem, now: Date, delete: Bool = false) throws {
        if delete {
            // Promote children in place, preserving their order and their own descendants.
            try run("SAVEPOINT remove_item")
            do {
                let tree = TaskTree(try items())
                if let current = tree.byID[item.id], let children = tree.children[item.id] {
                    var siblings = tree.children[current.parent, default: []]
                    if let i = siblings.firstIndex(where: { $0.id == item.id }) {
                        siblings.replaceSubrange(i...i, with: children)
                        try reorder(siblings, parent: current.parent)
                    }
                }
                try run("UPDATE tasks SET deleted=? WHERE id=?", [.date(now), .string(item.id)])
                try run("RELEASE remove_item")
            } catch {
                try? run("ROLLBACK TO remove_item")
                try? run("RELEASE remove_item")
                throw error
            }
        } else {
            try run(
                "UPDATE tasks SET completed=? WHERE id=?", [item.done ? .null : .date(now), .string(item.id)])
        }
    }
    @discardableResult func record(_ task: String?, start: Date, end: Date) throws -> Double {
        // Use the same timestamp precision as the SQLite aggregate on restart.
        let seconds = end.timeIntervalSince1970 - start.timeIntervalSince1970
        guard seconds > 0 else { return 0 }
        try run(
            "INSERT INTO spans(task,started,ended) VALUES(?,?,?)",
            [task.map(Value.string) ?? .null, .date(start), .date(end)])
        return seconds
    }
    func focusTotals() throws -> [String: Double] {
        var totals = [String: Double]()
        try run("SELECT IFNULL(task,''),SUM(ended-started) FROM spans GROUP BY task") { row in
            totals[string(row, 0)] = sqlite3_column_double(row, 1)
        }
        return totals
    }
    func finish(_ s: Session, at end: Date) throws {
        try run(
            "INSERT INTO rounds(id,task,ended) VALUES(?,?,?)",
            [.string(s.id), s.task.map(Value.string) ?? .null, .date(end)])
    }
    func report(_ p: Period) throws -> Report {
        var report = Report(p)
        let range: [Value] = [.date(p.first), .date(p.limit)]
        try run("SELECT id,title FROM tasks WHERE completed>=? AND completed<?", range) { r in
            let id = string(r, 0)
            report.tasks[id] = Contribution(id: id, title: string(r, 1), completed: true)
            report.completed += 1
        }
        try run(
            """
            SELECT IFNULL(s.task,''),IFNULL(t.title,'自由专注'),COUNT(*) FROM rounds s LEFT JOIN tasks t ON t.id=s.task
            WHERE s.ended>=? AND s.ended<? GROUP BY s.task
            """, range
        ) { r in
            let id = string(r, 0)
            let n = Int(sqlite3_column_int(r, 2))
            report.tasks[id, default: Contribution(id: id, title: string(r, 1))].rounds += n
            report.rounds += n
        }
        try run(
            """
            SELECT IFNULL(s.task,''),IFNULL(t.title,'自由专注'),s.started,s.ended FROM spans s LEFT JOIN tasks t ON t.id=s.task
            WHERE s.ended>? AND s.started<?
            """, range
        ) { r in
            report.include(string(r, 0), string(r, 1), start: date(r, 2), end: date(r, 3))
        }
        return report
    }
}
