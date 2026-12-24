import Foundation

/// Bytes sent and received in each slot of the timeline.
public struct TrafficTimeline: Sendable, Hashable {
    public struct Amount: Sendable, Hashable {
        public var sent: UInt64 = 0
        public var received: UInt64 = 0
        /// True when a connection didn't report its size, so the real amount
        /// is higher.
        public var isPartial = false

        public init() {}

        mutating func add(_ other: Amount) {
            sent = Self.sum(sent, other.sent)
            received = Self.sum(received, other.received)
            if other.isPartial { isPartial = true }
        }

        private static func sum(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
            let (value, overflow) = lhs.addingReportingOverflow(rhs)
            return overflow ? .max : value
        }
    }

    public let grid: TimelineGrid?
    public let bins: [Amount]

    public static let empty = TrafficTimeline(grid: nil, bins: [])

    public init(rows: [MonitorEventRow], grid: TimelineGrid?) {
        guard let grid else {
            self = .empty
            return
        }
        var bins = Array(repeating: Amount(), count: grid.count)
        for row in rows {
            guard let slot = grid.slot(containing: row.event.occurredAt) else { continue }
            bins[slot].add(Amount(row))
        }
        self.init(grid: grid, bins: bins)
    }

    private init(grid: TimelineGrid?, bins: [Amount]) {
        self.grid = grid
        self.bins = bins
    }

    /// The total of some slots, or of the whole range.
    public func total(in slots: ClosedRange<Int>? = nil) -> Amount {
        var total = Amount()
        for (slot, bin) in bins.enumerated() where slots?.contains(slot) ?? true { total.add(bin) }
        return total
    }
}

extension TrafficTimeline.Amount {
    init(_ row: MonitorEventRow) {
        // A blocked connection never moves data, so it has no size to report.
        guard row.event.outcome != .blocked else { return }
        sent = row.bytesOutbound ?? 0
        received = row.bytesInbound ?? 0
        isPartial = row.bytesOutbound == nil || row.bytesInbound == nil || row.coverage != .complete
    }
}

/// Bar heights for the timeline.
public enum TimelineBarLayout {
    /// Low enough for a small value and still easy to see.
    public static let minimumHeight = 2.0

    /// Points per unit that fit the tallest bar on both sides of the line.
    public static func scale(
        highest: Double, room: Double, lowest: Double, roomBelow: Double
    ) -> Double {
        let above = highest > 0 ? room / highest : .infinity
        let below = lowest > 0 ? roomBelow / lowest : .infinity
        let scale = min(above, below)
        return scale.isFinite ? scale : 0
    }

    /// The heights of the parts of one bar, in whole points. Every part above
    /// zero gets at least the minimum, and the tallest gives up the difference
    /// when they don't fit.
    public static func heights(_ values: [Double], scale: Double, room: Double) -> [Double] {
        var heights = values.map { $0 > 0 ? max(minimumHeight, ($0 * scale).rounded()) : 0 }
        let excess = heights.reduce(0, +) - room
        if excess > 0, let tallest = heights.indices.max(by: { heights[$0] < heights[$1] }) {
            heights[tallest] = max(minimumHeight, heights[tallest] - excess)
        }
        return heights
    }
}
