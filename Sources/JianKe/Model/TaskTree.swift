import Foundation

struct Placement: Equatable {
    let parent: String?
    var before: String? = nil
}

struct OutlineRow: Identifiable, Equatable {
    let item: TaskItem
    let depth: Int
    let total: Int
    let completed: Int
    var id: String { item.id }
    var inset: CGFloat { CGFloat(min(depth, 6)) * 17 }
    var progress: String? { total == 0 ? nil : "[\(completed)/\(total)]" }
}

struct TaskTree {
    let byID: [String: TaskItem]
    let children: [String?: [TaskItem]]
    init(_ items: [TaskItem]) {
        byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        children = Dictionary(grouping: items, by: { $0.parent })
    }
    func row(_ task: TaskItem, depth: Int = 0) -> OutlineRow {
        let group = children[task.id] ?? []
        return OutlineRow(item: task, depth: depth, total: group.count, completed: group.filter(\.done).count)
    }
    func pending(collapsed: Set<String>) -> [OutlineRow] {
        // Completed children stay in context so a check can be undone in place.
        var openBranches = Set<String>()
        for item in byID.values where !item.done {
            var key: String? = item.id
            while let id = key, openBranches.insert(id).inserted { key = byID[id]?.parent }
        }
        var list = [OutlineRow]()
        var stack = (children[nil] ?? []).filter { openBranches.contains($0.id) }.reversed().map { ($0, 0) }
        while let (item, level) = stack.popLast() {
            list.append(row(item, depth: level))
            if !collapsed.contains(item.id), let group = children[item.id] {
                stack.append(contentsOf: group.reversed().map { ($0, level + 1) })
            }
        }
        return list
    }
    func valid(_ source: String, to target: Placement) -> Bool {
        guard byID[source] != nil, target.before != source else { return false }
        if let next = target.before {
            guard let item = byID[next], item.parent == target.parent else { return false }
        }
        var key = target.parent
        var seen = Set<String>()
        while let id = key {
            guard id != source, seen.insert(id).inserted, let node = byID[id] else { return false }
            key = node.parent
        }
        return true
    }
    func after(_ key: String, removing source: String) -> Placement? {
        guard let item = byID[key], let group = children[item.parent],
            let i = group.firstIndex(where: { $0.id == key })
        else { return nil }
        return Placement(parent: item.parent, before: group.dropFirst(i + 1).first { $0.id != source }?.id)
    }
}

enum DropKind: Equatable { case child, above, below, root }
struct DropHint: Equatable {
    let row: String
    let kind: DropKind
    let target: Placement
    // Central area nests the dragged branch. Edges insert into a sibling list.
    static func resolve(source: String, point: CGPoint, frames: [String: CGRect], tree: TaskTree) -> DropHint? {
        guard let hit = frames.first(where: { $0.value.contains(point) }) else { return nil }
        guard let item = tree.byID[hit.key], hit.key != source else { return nil }
        let y = point.y - hit.value.minY
        let margin = min(11, hit.value.height * 0.25)
        var kind: DropKind
        let target: Placement
        if y < margin {
            kind = .above
            target = Placement(parent: item.parent, before: item.id)
        } else if y >= hit.value.height - margin {
            kind = .below
            guard let next = tree.after(item.id, removing: source) else { return nil }
            target = next
        } else {
            kind = .child
            target = Placement(parent: item.id)
        }
        return tree.valid(source, to: target) ? DropHint(row: item.id, kind: kind, target: target) : nil
    }
}

enum PanelPosition {
    static let initial = CGSize(width: 412, height: 596)
    static let minimum = CGSize(width: 380, height: 440)

    static func fit(origin: CGPoint, area: CGRect, size: CGSize = initial) -> CGRect {
        let width = min(area.width, max(minimum.width, size.width))
        let height = min(area.height, max(minimum.height, size.height))
        let x = max(area.minX, min(origin.x, area.maxX - width))
        let y = max(area.minY, min(origin.y, area.maxY - height))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func preferredScreen(for frame: CGRect, in screens: [CGRect]) -> CGRect? {
        var selected: CGRect?
        var largest: CGFloat = 0
        for screen in screens {
            let visible = screen.intersection(frame)
            if !visible.isNull && visible.width * visible.height > largest {
                largest = visible.width * visible.height
                selected = screen
            }
        }
        return selected
    }
}
