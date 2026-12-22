import Foundation

struct Period: Equatable {
    enum Unit: Int, CaseIterable, Identifiable {
        case day, week, month
        var id: Int { rawValue }
        var title: String { ["日", "周", "月"][rawValue] }
        var component: Calendar.Component { [.day, .weekOfYear, .month][rawValue] }
    }
    let unit: Unit
    let first: Date
    let limit: Date
    let edges: [Date]
    let calendar: Calendar
    init(_ unit: Unit, at date: Date, zone: TimeZone = .current) {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        cal.timeZone = zone
        let range = cal.dateInterval(of: unit.component, for: date)!
        self.unit = unit
        first = range.start
        limit = range.end
        calendar = cal
        var cuts = [range.start]
        while let last = cuts.last, last < range.end {
            let next = cal.date(byAdding: unit == .day ? .hour : .day, value: 1, to: last)!
            cuts.append(min(next, range.end))
        }
        edges = cuts
    }
    func shifted(_ change: Int) -> Period {
        Period(
            unit, at: calendar.date(byAdding: unit.component, value: change, to: first)!,
            zone: calendar.timeZone)
    }
    func contains(_ date: Date) -> Bool { first <= date && date < limit }
    func label(_ date: Date, year: Bool = true) -> String {
        let y = calendar.component(.year, from: date)
        let m = calendar.component(.month, from: date)
        let d = calendar.component(.day, from: date)
        return (year ? "\(y)年" : "") + "\(m)月" + (unit == .month ? "" : "\(d)日")
    }
    var title: String {
        guard unit == .week else { return label(first) }
        let last = limit.addingTimeInterval(-1)
        return label(first) + " – "
            + label(last, year: !calendar.isDate(first, equalTo: last, toGranularity: .year))
    }
}

struct Contribution: Identifiable {
    let id: String
    var title: String
    var seconds: Double = 0
    var completed = false
    var rounds = 0
}

struct Report {
    var period: Period
    var tasks = [String: Contribution]()
    var bins: [Double]
    var rounds = 0
    var completed = 0
    var seconds: Double { bins.reduce(0, +) }
    var ranked: [Contribution] {
        tasks.values.sorted { a, b in
            if a.seconds == b.seconds { return a.title < b.title }
            return a.seconds > b.seconds
        }
    }
    init(_ period: Period) {
        self.period = period
        bins = Array(repeating: 0, count: period.edges.count - 1)
    }
    mutating func include(_ task: String, _ title: String, start: Date, end: Date) {
        let lo = max(period.first, start)
        let hi = min(period.limit, end)
        guard hi > lo else { return }
        tasks[task, default: Contribution(id: task, title: title)].seconds += hi.timeIntervalSince(lo)
        for i in bins.indices where period.edges[i] < hi && period.edges[i + 1] > lo {
            bins[i] += min(hi, period.edges[i + 1]).timeIntervalSince(max(lo, period.edges[i]))
        }
    }
}
