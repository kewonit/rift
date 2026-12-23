import Foundation

/// The newest blocked connections for the menu bar, one for each app and
/// server, so an app that keeps trying doesn't fill the list.
public struct RecentlyBlocked: Sendable {
    public static let maximum = 10
    /// How many connections to look through before giving up.
    static let scanLimit = 2_000

    public private(set) var rows: [MonitorEventRow] = []
    private let limit: Int
    private var seen: Set<String> = []

    public init(limit: Int) { self.limit = min(max(0, limit), Self.maximum) }

    public var isFull: Bool { rows.count >= limit }

    /// Takes connections newest first.
    public mutating func add(_ row: MonitorEventRow) {
        guard !isFull, row.event.kind == .decision, row.event.outcome == .blocked else { return }
        guard seen.insert(Self.app(row) + "\n" + Self.server(row)).inserted else { return }
        rows.append(row)
    }

    public static func rows(in rows: [MonitorEventRow], limit: Int) -> [MonitorEventRow] {
        var result = RecentlyBlocked(limit: limit)
        for row in rows where !result.isFull { result.add(row) }
        return result.rows
    }

    public static func app(_ row: MonitorEventRow) -> String { MonitorQuery.applicationLabel(row) }

    /// The server's name, or its address when it has no name.
    public static func server(_ row: MonitorEventRow) -> String {
        guard let endpoint = row.event.flow.destinationEndpoint else { return MonitorQuery.endpointLabel(row) }
        return endpoint.hostname?.ascii ?? endpoint.address.description
    }
}

extension HistoryRepository {
    /// The newest blocked connections since `start`. Reads one saved
    /// connection at a time and stops as soon as it has enough.
    public func recentlyBlocked(limit: Int, since start: Date) throws -> [MonitorEventRow] {
        var result = RecentlyBlocked(limit: limit)
        guard !result.isFull else { return [] }
        struct Finished: Error {}
        do {
            try database.read { database in
                try HistoryRepositoryStorage.forEachMonitorRow(
                    in: database, coverage: HistoryCoverageStore.snapshot(in: database), limit: RecentlyBlocked.scanLimit
                ) { row in
                    guard row.event.occurredAt >= start, !result.isFull else { throw Finished() }
                    result.add(row)
                }
            }
        } catch is Finished {}
        return result.rows
    }
}
