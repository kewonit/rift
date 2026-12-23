import Foundation

/// Holds a list still while someone is using it, so a row can't move under the
/// pointer just before a click.
public enum MonitorHierarchyOrder {
    /// Rows past this many aren't kept once they've left the list.
    static let maximumRetainedRows = 2_000

    /// - Parameter retainsMissing: keeps rows that have left the list, so the
    ///   rows below them don't move up.
    public static func keepingPositions(
        of previous: [MonitorHierarchyNode],
        in updated: [MonitorHierarchyNode],
        retainsMissing: Bool = false
    ) -> [MonitorHierarchyNode] {
        var remaining = Dictionary(updated.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let retains = retainsMissing && previous.count < maximumRetainedRows
        var kept: [MonitorHierarchyNode] = []
        kept.reserveCapacity(max(previous.count, updated.count))
        for old in previous {
            guard var node = remaining.removeValue(forKey: old.id) else {
                if retains { kept.append(old) }
                continue
            }
            if let newChildren = node.children, let oldChildren = old.children {
                node.children = keepingPositions(of: oldChildren, in: newChildren, retainsMissing: retains)
            }
            kept.append(node)
        }
        // Rows that are new join the end, in their own order.
        for node in updated where remaining[node.id] != nil { kept.append(node) }
        return kept
    }

    /// The connections behind `kept` that `updated` no longer has.
    public static func retainedEventIDs(
        in kept: [MonitorHierarchyNode],
        missingFrom lookup: Set<String>
    ) -> Set<String> {
        kept.reduce(into: Set<String>()) { $0.formUnion($1.eventIDs) }.subtracting(lookup)
    }
}

/// When the list holds still: while someone points at it, scrolls it, has a
/// menu open, or has just moved the selection with the keyboard.
public struct MonitorListHold: Sendable, Equatable {
    /// How long the list stays still after the last key press.
    public static let keyboardPause: TimeInterval = 3

    public var pointerIsOver = false
    public var menuIsOpen = false
    public var isScrolling = false
    public private(set) var keyboardUntil: Date?

    public init() {}

    public mutating func usedKeyboard(at now: Date) {
        keyboardUntil = now.addingTimeInterval(Self.keyboardPause)
    }

    public func isActive(at now: Date) -> Bool {
        pointerIsOver || menuIsOpen || isScrolling || keyboardUntil.map { now < $0 } == true
    }
}
