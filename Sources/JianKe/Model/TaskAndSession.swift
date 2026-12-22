import Foundation

struct TaskItem: Identifiable, Equatable {
    var id: String
    var title: String
    var completed: Date?
    var parent: String? = nil
    var rank: Int = 0
    var done: Bool { completed != nil }
}

enum Phase: String, Codable {
    case focus, ready, rest, rested
    var ticking: Bool { self == .focus || self == .rest }
}

struct Session: Codable, Equatable {
    var id = UUID().uuidString
    var task: String?
    var phase: Phase
    var length: Double
    var accumulated: Double = 0
    var start: Date?
    var running: Bool { phase.ticking && start != nil }
}

struct Preferences: Codable {
    var focus = 25
    var rest = 5
}
struct Snapshot: Codable {
    var session: Session?
    var preferences = Preferences()
}
