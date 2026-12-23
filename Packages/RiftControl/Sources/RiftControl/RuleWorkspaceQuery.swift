import RiftCore
import Foundation

/// What the Rules page lists: the sidebar selection, the Show menu, the search
/// field, one app if asked for, and the order.
public struct RuleListQuery: Sendable, Equatable {
    public var collection: RuleCollectionFilter = .all
    public var filter: RuleListFilter = .all {
        didSet { if filter != oldValue { sortForFilter(after: oldValue) } }
    }
    public var search = ""
    /// Lists only rules that can apply to this app.
    public var application: ProcessIdentity?
    public var sort = [RuleListSort(.app)]
    /// The order to go back to after a filter that has its own.
    private var sortBeforeFilter: [RuleListSort]?

    public init() {}

    /// Whether something other than the sidebar hides rules.
    public var isFiltered: Bool {
        filter != .all || application != nil || !RuleListSearch.tokens(search).isEmpty
    }

    public var sortsByPrecedence: Bool {
        get { sort.first?.key == .precedence }
        set {
            guard newValue != sortsByPrecedence else { return }
            sort = [RuleListSort(newValue ? .precedence : .app)]
        }
    }

    /// Shows every rule in the sidebar selection.
    public mutating func clearFilters() {
        filter = .all
        application = nil
        search = ""
    }

    public struct Result: Sendable {
        public let rows: [RuleListRow]
        /// How many rows the sidebar selection holds without any filter.
        public let total: Int
        /// How many servers the blocklist selected in the sidebar has.
        var blocklistServers: Int?

        public static let empty = Result(rows: [], total: 0)

        /// “3 of 42 rules”, or “1,240 servers” for a blocklist, which is one row.
        public var count: String {
            if let blocklistServers, rows.count == total { return RulePlainLanguage.serverCount(blocklistServers) }
            return RulePlainLanguage.ruleCount(shown: rows.count, total: total)
        }
    }

    /// - Parameter redundant: What `RuleRedundancy` found, for that filter.
    public func rows(in list: RuleList, redundant: Set<UUID> = [], now: Date = Date()) -> Result {
        let collected = collection == .all ? list.rows : list.rows.filter { collection.includes($0.rule) }
        let tokens = RuleListSearch.tokens(search)
        let shown = !isFiltered ? collected : collected.filter { row in
            filter.includes(row, redundant: redundant, now: now)
                && (application.map(row.canApply) ?? true)
                && RuleListSearch.matches(row.searchText, tokens: tokens)
        }
        var result = Result(rows: RuleListSort.sorted(shown, by: sort, now: now), total: collected.count)
        if case .blocklist = collection { result.blocklistServers = collected.first?.blocklistServers }
        return result
    }

    private mutating func sortForFilter(after previous: RuleListFilter) {
        let current = previous.sort.map { sort == [$0] } ?? false ? sortBeforeFilter ?? [RuleListSort(.app)] : sort
        sortBeforeFilter = filter.sort == nil ? nil : current
        sort = filter.sort.map { [$0] } ?? current
    }
}

/// Finds text in rules. Bytes are compared instead of characters, so a search
/// of a blocklist with 100,000 names keeps up with typing.
enum RuleListSearch {
    static func text(
        _ rules: [Rule], appName: String, actionLabel: String, server: String, source: String,
        profile: String?, group: String?
    ) -> [UInt8] {
        let rule = rules[0]
        var parts = [appName, actionLabel, server, source, transport(rule.transportProtocol), rule.notes]
        parts += [profile, group].compactMap { $0 }
        parts += RulePlainLanguage.identities(rule.process).map(MonitorQuery.identityLabel)
        if let port = rule.port { parts.append(port.text()) }
        for rule in rules { parts += RulePlainLanguage.names(rule.destination) }
        return normalized(parts.joined(separator: "\n"))
    }

    static func tokens(_ search: String) -> [[UInt8]] {
        search.split(whereSeparator: \.isWhitespace).map { normalized(String($0)) }.filter { !$0.isEmpty }
    }

    static func matches(_ text: [UInt8], tokens: [[UInt8]]) -> Bool {
        tokens.allSatisfy { token in
            text.withUnsafeBytes { text in
                token.withUnsafeBytes { memmem(text.baseAddress!, text.count, $0.baseAddress!, $0.count) != nil }
            }
        }
    }

    private static func transport(_ value: ProtocolCondition) -> String {
        switch value {
        case .tcp: "TCP"
        case .udp: "UDP"
        case .anySupportedProtocol: "TCP UDP"
        }
    }

    private static func normalized(_ value: String) -> [UInt8] {
        Array(value.precomposedStringWithCanonicalMapping.lowercased(with: Locale(identifier: "en_US_POSIX")).utf8)
    }
}
