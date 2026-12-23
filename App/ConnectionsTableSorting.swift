import RiftControl
import SwiftUI

/// The values the column headers sort by. The feed does the sorting. These
/// only connect a header to its column.
extension MonitorHierarchyNode {
    var sortCountry: String { country ?? "" }
    var sortDecision: Int { aggregate.denied }
    var sortRule: String { ruleWord ?? "" }
    var sortReceived: UInt64 { aggregate.bytesInbound ?? 0 }
    var sortSent: UInt64 { aggregate.bytesOutbound ?? 0 }
}

enum ConnectionsTableSorting {
    typealias Comparator = KeyPathComparator<MonitorHierarchyNode>
    typealias Column = MonitorHierarchySort.Column

    /// The header a sort shows its arrow in, with its direction.
    static func comparator(_ column: Column, ascending: Bool? = nil) -> Comparator {
        let order: SortOrder = (ascending ?? MonitorHierarchySort.startsAscending(column)) ? .forward : .reverse
        return switch column {
        case .name: Comparator(\.title, order: order)
        case .app: Comparator(\.appLabel, order: order)
        case .country: Comparator(\.sortCountry, order: order)
        case .decision: Comparator(\.sortDecision, order: order)
        case .rule: Comparator(\.sortRule, order: order)
        case .received: Comparator(\.sortReceived, order: order)
        case .sent: Comparator(\.sortSent, order: order)
        case .count: Comparator(\.aggregate.flowCount, order: order)
        case .firstSeen: Comparator(\.firstSeen, order: order)
        case .lastSeen: Comparator(\.aggregate.lastSeen, order: order)
        }
    }

    /// The sort a clicked header asks for.
    static func sort(for comparators: [Comparator]) -> MonitorHierarchySort? {
        guard let clicked = comparators.first,
              let column = Column.allCases.first(where: { comparator($0).keyPath == clicked.keyPath }) else { return nil }
        return MonitorHierarchySort(column, ascending: clicked.order == .forward)
    }
}

/// The Map search that shows only a row's app or server.
enum ConnectionFocus {
    static func title(for node: MonitorHierarchyNode) -> String {
        node.kind == .application || node.kind == .helper
            ? String(localized: "Show Only This App") : String(localized: "Show Only This Server")
    }

    static func search(for node: MonitorHierarchyNode) -> String? {
        let value = node.title.replacingOccurrences(of: "\"", with: "")
        guard !value.isEmpty else { return nil }
        return switch node.kind {
        case .application, .helper: "app:\"\(value)\""
        case .hostname, .route: "host:\(value)"
        case .domain: "domain:\(value)"
        case .address: "ip:\(value)"
        case .country, .flow: nil
        }
    }
}
