import Foundation
import RiftCore

/// The column and direction that order the connections table.
public struct MonitorHierarchySort: Sendable, Hashable {
    public enum Column: String, Sendable, Hashable, CaseIterable {
        case name, app, country, decision, rule, received, sent, count, firstSeen, lastSeen
    }

    public var column: Column
    public var ascending: Bool

    public static let mostRecent = MonitorHierarchySort(.lastSeen)

    /// Text starts at A. Numbers, dates and decisions start with the largest,
    /// the latest and the most blocked.
    public init(_ column: Column, ascending: Bool? = nil) {
        self.column = column
        self.ascending = ascending ?? Self.startsAscending(column)
    }

    public static func startsAscending(_ column: Column) -> Bool {
        switch column {
        case .name, .app, .country, .rule: true
        case .decision, .received, .sent, .count, .firstSeen, .lastSeen: false
        }
    }

    /// Orders a list and the rows inside its groups.
    public func sorted(_ nodes: [MonitorHierarchyNode]) -> [MonitorHierarchyNode] {
        nodes.map { node in
            guard let children = node.children, children.count > 1 || children.first?.children != nil else { return node }
            var node = node
            node.children = sorted(children)
            return node
        }.sorted(by: precedes)
    }

    public func precedes(_ lhs: MonitorHierarchyNode, _ rhs: MonitorHierarchyNode) -> Bool {
        let order = compare(lhs, rhs)
        guard order != .orderedSame else {
            // Equal rows go newest first, then by ID so they never swap.
            if lhs.aggregate.lastSeen != rhs.aggregate.lastSeen { return lhs.aggregate.lastSeen > rhs.aggregate.lastSeen }
            return lhs.id < rhs.id
        }
        return (order == .orderedAscending) == ascending
    }

    private func compare(_ lhs: MonitorHierarchyNode, _ rhs: MonitorHierarchyNode) -> ComparisonResult {
        switch column {
        case .name: lhs.title.localizedStandardCompare(rhs.title)
        case .app: lhs.appLabel.localizedStandardCompare(rhs.appLabel)
        case .country: (lhs.country ?? "").localizedStandardCompare(rhs.country ?? "")
        case .rule: (lhs.ruleWord ?? "").localizedStandardCompare(rhs.ruleWord ?? "")
        case .decision: Self.compare(lhs.decisionWord.severity, rhs.decisionWord.severity)
        case .received: Self.compare(lhs.aggregate.bytesInbound ?? 0, rhs.aggregate.bytesInbound ?? 0)
        case .sent: Self.compare(lhs.aggregate.bytesOutbound ?? 0, rhs.aggregate.bytesOutbound ?? 0)
        case .count: Self.compare(lhs.aggregate.flowCount, rhs.aggregate.flowCount)
        case .firstSeen: Self.compare(lhs.firstSeen, rhs.firstSeen)
        case .lastSeen: Self.compare(lhs.aggregate.lastSeen, rhs.aggregate.lastSeen)
        }
    }

    private static func compare<Value: Comparable>(_ lhs: Value, _ rhs: Value) -> ComparisonResult {
        lhs == rhs ? .orderedSame : (lhs < rhs ? .orderedAscending : .orderedDescending)
    }
}
