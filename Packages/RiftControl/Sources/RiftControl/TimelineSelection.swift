import Foundation

/// The slots someone chose in the timeline. The anchor is where they started,
/// and the head is the end that moves.
public struct TimelineSelection: Sendable, Hashable {
    public let anchor: Int
    public let head: Int

    public var slots: ClosedRange<Int> { min(anchor, head)...max(anchor, head) }

    public init(slot: Int) {
        self.init(anchor: slot, head: slot)
    }

    private init(anchor: Int, head: Int) {
        self.anchor = anchor
        self.head = head
    }

    /// The slots a chosen range covers. Nil when none of it is on the chart.
    public init?(_ range: ClosedRange<Date>, in grid: TimelineGrid) {
        guard let first = grid.edges.first, let last = grid.edges.last,
              range.upperBound >= first, range.lowerBound < last else { return nil }
        let lower = grid.slot(containing: range.lowerBound) ?? 0
        let upper = grid.slot(containing: range.upperBound) ?? grid.count - 1
        self.init(anchor: lower, head: upper)
    }

    /// The same start, reaching to another slot, as in a drag.
    public func extended(to slot: Int) -> TimelineSelection {
        TimelineSelection(anchor: anchor, head: slot)
    }

    /// The same start, reaching further, as with Shift and an arrow key.
    public func extended(by offset: Int, in grid: TimelineGrid) -> TimelineSelection {
        extended(to: Self.clamp(head + offset, in: grid))
    }

    /// One slot, beside the end that moved last, as with an arrow key.
    public func moved(by offset: Int, in grid: TimelineGrid) -> TimelineSelection {
        TimelineSelection(slot: Self.clamp(head + offset, in: grid))
    }

    private static func clamp(_ slot: Int, in grid: TimelineGrid) -> Int {
        min(max(slot, 0), grid.count - 1)
    }
}
