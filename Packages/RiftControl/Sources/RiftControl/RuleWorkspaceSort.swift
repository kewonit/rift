import Foundation

/// What a column of the Rules table sorts by. `changed` and `precedence` have
/// no column of their own.
public struct RuleListSort: Hashable, Sendable {
    public enum Key: Sendable, Hashable, CaseIterable {
        case enabled, app, action, server, status
        case port, profile, group, source, timesUsed, lastUsed, expires
        case changed
        /// The order the filter ranks rules in, starting with the one that wins.
        case precedence
    }

    public let key: Key
    public var order: SortOrder

    public init(_ key: Key, order: SortOrder = .forward) {
        self.key = key
        self.order = order
    }

    /// Rows that tie on every key stay in app order, then server order, in
    /// either direction.
    static func sorted(_ rows: [RuleListRow], by sort: [RuleListSort], now: Date) -> [RuleListRow] {
        guard let first = sort.first, sort != [RuleListSort(.app)] else { return rows }
        // Only the numbers move while sorting. Moving whole rows is far slower.
        let others = Array(sort.dropFirst())
        let keyed = rows.enumerated().map { index, row in
            (index: index, key: first.signed(row, now: now), rest: others.map { $0.signed(row, now: now) })
        }
        let ordered = keyed.sorted { lhs, rhs in
            if lhs.key != rhs.key { return lhs.key < rhs.key }
            for (left, right) in zip(lhs.rest, rhs.rest) where left != right { return left < right }
            return lhs.index < rhs.index
        }
        return ordered.map { rows[$0.index] }
    }

    private func signed(_ row: RuleListRow, now: Date) -> Double {
        let value = row.sortValue(key, now: now)
        return order == .forward ? value : -value
    }
}

extension RuleListRow {
    /// The row's place in a column, as a number, so that sorting never
    /// compares text.
    func sortValue(_ key: RuleListSort.Key, now: Date) -> Double {
        switch key {
        case .enabled: rule.isEnabled ? 0 : 1
        case .app: Double(ranks.app)
        case .action: Double(ranks.action)
        case .server: Double(ranks.server)
        case .status: statusValue(now: now)
        case .port: rule.port.map { Double($0.lowerBound) } ?? 0
        case .profile: Double(ranks.profile)
        case .group: Double(ranks.group)
        case .source: Double(ranks.source)
        case .timesUsed: Double(value.usage.lowerBoundCount)
        case .lastUsed: value.usage.lastUsedAt?.timeIntervalSinceReferenceDate ?? -.greatestFiniteMagnitude
        case .expires: rule.expiresAt?.timeIntervalSinceReferenceDate ?? .greatestFiniteMagnitude
        case .changed: rule.modifiedAt.timeIntervalSinceReferenceDate
        case .precedence: Double(ranks.precedence)
        }
    }

    /// Rules in effect first, then the ones that end, soonest first.
    private func statusValue(now: Date) -> Double {
        let place: Double = switch state(at: now) {
        case .active: rule.expiresAt == nil ? 0 : 1
        case .waitingForFilter: 2
        case .notApplied: 3
        case .otherProfile: 4
        case .groupOff: 5
        case .off: 6
        case .expired: 7
        }
        guard place == 1, let end = rule.expiresAt else { return place }
        // Less than 1, so an ending rule never passes the next state.
        let remaining = max(0, end.timeIntervalSince(now))
        return place + remaining / (remaining + 86_400)
    }
}
