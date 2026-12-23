import RiftCore
import Foundation

/// One row of the Rules table. The text and order of every column are worked
/// out ahead, so scrolling, sorting and searching only read them.
public struct RuleListRow: Sendable, Identifiable {
    public let value: RuleRowViewValue
    /// The rules this row stands for. A long blocklist is stored as many
    /// rules, but it's one row.
    public let ruleIDs: [UUID]
    /// Nil when the rule covers any app.
    public let application: ProcessIdentity?
    public let appName: String
    /// Which developer and code the name stands for.
    public let appDetail: String?
    public let server: String
    /// How many characters at the start of `server` are the name of the first
    /// server or the blocklist. When space is short, the rest is cut first.
    public let serverNameLength: Int
    /// Every server, when the column can't show them all.
    public let serverDetail: String
    /// How many servers a blocklist has, in all of its rules. Nil for other rules.
    public let blocklistServers: Int?
    public let port: String
    public let profile: String?
    public let group: String?
    public let source: String
    public let timesUsed: String?
    let ranks: Ranks
    /// Lowercase UTF-8, searched as bytes.
    let searchText: [UInt8]

    /// Where the row comes in each column that sorts by text.
    struct Ranks: Sendable {
        var app = 0, server = 0, action = 0, profile = 0, group = 0, source = 0, precedence = 0
    }

    public var id: UUID { value.id }
    public var rule: Rule { value.rule }

    /// Whether the rule can be changed, turned off or deleted here.
    public var isEditable: Bool {
        !rule.flags.contains(.protected) && !rule.flags.contains(.sourceManaged)
    }

    /// The rule's state, which can change without the rule changing: a
    /// temporary rule expires.
    public func state(at now: Date) -> RuleEffectiveState {
        let state = value.effectiveState
        guard state.isInEffect, let end = rule.expiresAt, end <= now else { return state }
        return .expired
    }

    /// Whether the rule can decide a connection of `application`: it covers
    /// that app, any app, or the app together with one of its helpers.
    public func canApply(to application: ProcessIdentity) -> Bool {
        switch rule.process {
        case .anyProcess: true
        case .exact(let identity): identity == application
        case .appViaHelper(let app, let helper): app == application || helper == application
        }
    }
}

/// Every rule as a row, sorted by app and then server.
public struct RuleList: Sendable {
    public let rows: [RuleListRow]
    /// The apps rules are about, to look up their names.
    public let applications: Set<ProcessIdentity>
    /// Which row shows a rule.
    private let rowIDs: [UUID: UUID]

    public static let empty = RuleList(rows: [], applications: [], rowIDs: [:])

    private init(rows: [RuleListRow], applications: Set<ProcessIdentity>, rowIDs: [UUID: UUID]) {
        self.rows = rows
        self.applications = applications
        self.rowIDs = rowIDs
    }

    /// The rows that show `ruleIDs`. Rules that no longer exist are left out.
    public func rows(showing ruleIDs: Set<UUID>) -> Set<UUID> {
        Set(ruleIDs.compactMap { rowIDs[$0] })
    }

    /// - Parameter appNames: Names Rift has verified, such as “Google Chrome”.
    ///   An app without one is listed by its signing identifier.
    public init(
        snapshot: RuleWorkspaceSnapshot,
        appNames: [ProcessIdentity: String] = [:],
        now: Date = Date()
    ) {
        let configuration = snapshot.configuration
        let context = RuleWorkspaceQueryContext(configuration: configuration, now: now)
        let entries = Self.entries(configuration.rules)
        let applications = Set(configuration.rules.flatMap { RulePlainLanguage.identities($0.process) })
        let names = RulePlainLanguage.appNames(applications, verified: appNames)

        var rowIDs: [UUID: UUID] = [:]
        var drafts: [Draft] = []
        drafts.reserveCapacity(entries.count)
        for rules in entries {
            for rule in rules { rowIDs[rule.id] = rules[0].id }
            drafts.append(Draft(rules, snapshot: snapshot, context: context, names: names))
        }
        self.rows = Self.ranked(drafts)
        self.applications = applications
        self.rowIDs = rowIDs
    }

    /// The rules of each row: one, or all of a blocklist's.
    private static func entries(_ rules: [Rule]) -> [[Rule]] {
        var entries: [[Rule]] = []
        entries.reserveCapacity(rules.count)
        var blocklists: [UUID: Int] = [:]
        for rule in rules {
            guard case .blocklist(let source) = rule.source else {
                entries.append([rule])
                continue
            }
            if let index = blocklists[source] {
                entries[index].append(rule)
            } else {
                blocklists[source] = entries.count
                entries.append([rule])
            }
        }
        return entries
    }

    private static func ranked(_ drafts: [Draft]) -> [RuleListRow] {
        func ranks(_ text: (Draft) -> String) -> [String: Int] {
            let sorted = Set(drafts.map(text)).sorted { lhs, rhs in
                let order = lhs.localizedStandardCompare(rhs)
                return order == .orderedSame ? lhs < rhs : order == .orderedAscending
            }
            return Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1, $0) })
        }
        let apps = ranks(\.appSort), servers = ranks(\.server), actions = ranks(\.value.actionLabel)
        let profiles = ranks { $0.profile ?? "" }, groups = ranks { $0.group ?? "" }, sources = ranks(\.source)
        var precedence = [Int](repeating: 0, count: drafts.count)
        let winning = drafts.indices.sorted { RuleOrdering.precedes(drafts[$0].value.rule, drafts[$1].value.rule) }
        for (place, index) in winning.enumerated() { precedence[index] = place }

        let rows = drafts.enumerated().map { index, draft in
            draft.row(RuleListRow.Ranks(
                app: apps[draft.appSort] ?? 0, server: servers[draft.server] ?? 0,
                action: actions[draft.value.actionLabel] ?? 0, profile: profiles[draft.profile ?? ""] ?? 0,
                group: groups[draft.group ?? ""] ?? 0, source: sources[draft.source] ?? 0,
                precedence: precedence[index]
            ))
        }
        return rows.sorted {
            if $0.ranks.app != $1.ranks.app { return $0.ranks.app < $1.ranks.app }
            if $0.ranks.server != $1.ranks.server { return $0.ranks.server < $1.ranks.server }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

/// A row before it's known where it comes in each column.
private struct Draft {
    let value: RuleRowViewValue
    let ruleIDs: [UUID]
    let application: ProcessIdentity?
    let appName: String
    /// The name without the marks that keep text direction apart.
    let appSort: String
    let appDetail: String?
    let server: String
    let serverNameLength: Int
    let serverDetail: String
    let blocklistServers: Int?
    let profile: String?
    let group: String?
    let source: String
    let searchText: [UInt8]

    init(
        _ rules: [Rule],
        snapshot: RuleWorkspaceSnapshot,
        context: RuleWorkspaceQueryContext,
        names: [ProcessIdentity: String]
    ) {
        let rule = rules[0]
        value = RuleRowViewValue(
            rule: rule, state: snapshot.enforcementState, generation: snapshot.generation,
            usage: RuleUsageValue.combined(rules.map { snapshot.usage[$0.id] }), context: context
        )
        ruleIDs = rules.map(\.id)
        let identities = RulePlainLanguage.identities(rule.process)
        application = identities.first
        appSort = RulePlainLanguage.app(rule.process, names: names)
        appName = DisplaySanitizer.plainText(appSort)
        appDetail = identities.isEmpty ? nil : identities.map(RuleWorkspacePresentation.identity).joined(separator: "\n")
        if case .blocklist(let id) = rule.source {
            let count = rules.reduce(0) { $0 + RulePlainLanguage.names($1.destination).count }
            let name = RulePlainLanguage.blocklistName(context.blocklistNames[id])
            let summary = RulePlainLanguage.blocklist(name, servers: count)
            server = summary
            serverNameLength = summary.hasPrefix(name) ? name.count : 0
            serverDetail = summary
            blocklistServers = count
        } else {
            let summary = RulePlainLanguage.serverSummary(rule), first = RulePlainLanguage.names(rule.destination).first
            server = summary
            serverNameLength = first.map { summary.hasPrefix($0) ? $0.count : 0 } ?? 0
            serverDetail = RulePlainLanguage.serverDetail(rule)
            blocklistServers = nil
        }
        profile = rule.profileID.map { context.profileNames[$0].map { DisplaySanitizer.plainText($0) } ?? "—" }
        group = rule.localGroupID.map { context.localGroupNames[$0].map { DisplaySanitizer.plainText($0) } ?? "—" }
        source = RulePlainLanguage.source(rule)
        searchText = RuleListSearch.text(
            rules, appName: appSort, actionLabel: value.actionLabel, server: server, source: source,
            profile: profile, group: group
        )
    }

    func row(_ ranks: RuleListRow.Ranks) -> RuleListRow {
        RuleListRow(
            value: value, ruleIDs: ruleIDs, application: application, appName: appName, appDetail: appDetail,
            server: server, serverNameLength: serverNameLength, serverDetail: serverDetail,
            blocklistServers: blocklistServers,
            port: RulePlainLanguage.port(value.rule.port),
            profile: profile, group: group, source: source, timesUsed: RulePlainLanguage.timesUsed(value.usage),
            ranks: ranks, searchText: searchText
        )
    }
}

extension RuleUsageValue {
    /// The usage of a blocklist's rules together. Missing history for one of
    /// them makes the total a lower bound.
    static func combined(_ values: [RuleUsageValue?]) -> RuleUsageValue {
        var total = 0
        var last: Date?
        var coverage = HistoryCoverage.complete
        for value in values {
            guard let value else { coverage = .gap; continue }
            let sum = total.addingReportingOverflow(value.lowerBoundCount)
            total = sum.overflow ? .max : sum.partialValue
            last = [last, value.lastUsedAt].compactMap { $0 }.max()
            if value.coverage != .complete, coverage == .complete { coverage = value.coverage }
        }
        return RuleUsageValue(lowerBoundCount: total, lastUsedAt: last, coverage: coverage)
    }
}
