import Foundation
import RiftCore

/// When each app first connected to each server, from the connections Rift has
/// saved. The Map uses it for First Seen and for the New Today filter.
public struct MonitorFirstSeen: Sendable, Equatable {
    private struct Pair: Hashable {
        let app: ProcessIdentity?
        let server: String

        init(_ row: MonitorEventRow) {
            app = row.event.flow.sourceAppIdentity ?? row.event.flow.sourceProcessIdentity
            server = ReviewQueue.destinationLabel(row)
        }
    }

    private var dates: [Pair: Date] = [:]

    public init() {}

    public init(rows: [MonitorEventRow]) {
        for row in rows {
            let pair = Pair(row)
            dates[pair] = min(dates[pair] ?? .distantFuture, row.event.occurredAt)
        }
    }

    public var isEmpty: Bool { dates.isEmpty }

    /// The first connection from this row's app to its server. A pair that
    /// isn't in history yet was first seen with this row.
    public func date(for row: MonitorEventRow) -> Date {
        guard !dates.isEmpty else { return row.event.occurredAt }
        return min(dates[Pair(row)] ?? .distantFuture, row.event.occurredAt)
    }
}
