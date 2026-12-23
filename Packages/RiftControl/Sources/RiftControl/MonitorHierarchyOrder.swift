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

/// When the list holds still: while someone moves the pointer over it, scrolls
/// it, has a menu or dialog open, or has just used the keyboard. A pointer that
/// only rests there lets go, so the list can't stay frozen for long.
public struct MonitorListHold: Sendable, Equatable {
    /// How long the list stays still after the last key press or click.
    public static let keyboardPause: TimeInterval = 3
    /// How long it stays still after the pointer stops moving.
    public static let pointerPause: TimeInterval = 4

    public var menuIsOpen = false
    public var dialogIsOpen = false
    public var isScrolling = false
    private var pointerUntil: Date?
    private var keyboardUntil: Date?

    public init() {}

    public mutating func movedPointer(at now: Date) {
        pointerUntil = now.addingTimeInterval(Self.pointerPause)
    }

    public mutating func pointerLeft() { pointerUntil = nil }

    public mutating func usedKeyboard(at now: Date) {
        keyboardUntil = now.addingTimeInterval(Self.keyboardPause)
    }

    /// The window lost focus or was hidden. An open menu or dialog still
    /// needs the row it was opened for to stay in place.
    public mutating func leftWindow() {
        pointerUntil = nil
        keyboardUntil = nil
        isScrolling = false
    }

    public func isActive(at now: Date) -> Bool {
        menuIsOpen || dialogIsOpen || isScrolling || release(after: now) != nil
    }

    /// When the pointer and keyboard let go, or nil if they already have.
    public func release(after now: Date) -> Date? {
        [pointerUntil, keyboardUntil].compactMap { $0 }.filter { $0 > now }.max()
    }
}
