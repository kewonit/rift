import Foundation
import RiftCore

/// Allow or Block for several rows at once: what each row's rule covers, and
/// the words that ask for confirmation.
public struct MonitorBulkDecision: Sendable, Identifiable {
    /// One rule, made from the newest connection it covers.
    public struct Item: Sendable {
        public let row: MonitorEventRow
        public let breadth: MonitorRuleBreadth
        /// The server the row names, or nil when the rule covers a whole app.
        let server: String?

        init(row: MonitorEventRow, breadth: MonitorRuleBreadth, server: String) {
            self.row = row
            self.breadth = breadth
            self.server = breadth == .allDestinations ? nil : server
        }

        var app: ProcessIdentity? { row.event.flow.sourceAppIdentity ?? row.event.flow.sourceProcessIdentity }
    }

    public let id = UUID()
    public let action: FilterAction
    public let items: [Item]
    /// Selected rows that no rule can stand for, such as a country.
    public let leftOut: Int
    /// Selected rows whose last rule the filter hasn't applied yet.
    public let waiting: Int
    private let appNames: [String]

    /// Nil when nothing selected can be decided.
    /// - Parameters:
    ///   - rows: the connections behind a row, newest first.
    ///   - name: the app's name on screen.
    public init?(
        action: FilterAction,
        nodes: [MonitorHierarchyNode],
        rows: (MonitorHierarchyNode) -> [MonitorEventRow],
        name: (MonitorEventRow) -> String,
        suffixes: PublicSuffixList = .shared
    ) {
        var items: [Item] = []
        var leftOut = 0
        var waiting = 0
        _ = MonitorSelectionResolver.withoutNested(nodes) { node in
            guard !node.ruleCoverage.state.isWaiting else {
                waiting += 1
                return false
            }
            let made = Self.items(kind: node.kind, rows: rows(node), suffixes: suffixes)
            if made.isEmpty { leftOut += 1 }
            items += made
            return !made.isEmpty
        }
        self.init(action: action, items: items, leftOut: leftOut, waiting: waiting, name: name)
    }

    public init?(
        action: FilterAction,
        items: [Item],
        leftOut: Int = 0,
        waiting: Int = 0,
        name: (MonitorEventRow) -> String
    ) {
        guard !items.isEmpty else { return nil }
        self.action = action
        self.items = items
        self.leftOut = leftOut
        self.waiting = waiting
        var seen: Set<ProcessIdentity?> = []
        appNames = items.compactMap { seen.insert($0.app).inserted ? name($0.row) : nil }
    }

    /// The rules one row needs. A server that several apps used needs one for
    /// each app, because a rule names its app.
    public static func items(
        kind: MonitorHierarchyKind,
        rows: [MonitorEventRow],
        suffixes: PublicSuffixList = .shared
    ) -> [Item] {
        var order: [RuleOwner] = []
        var groups: [RuleOwner: [MonitorEventRow]] = [:]
        for row in rows {
            guard let seed = MonitorExactRuleSeed.make(from: row) else { return [] }
            let owner = RuleOwner(process: seed.process, owner: seed.owner, direction: seed.direction)
            if groups[owner] == nil { order.append(owner) }
            groups[owner, default: []].append(row)
        }
        return order.compactMap { owner in
            guard let members = groups[owner], let newest = members.first,
                  let breadth = MonitorRuleScope.quickBreadth(
                      for: kind, options: MonitorRuleScope.options(for: members, suffixes: suffixes)
                  ) else { return nil }
            let domain = breadth == .thisDomain ? MonitorRuleScope.domain(for: newest, suffixes: suffixes)?.ascii : nil
            return Item(row: newest, breadth: breadth, server: domain ?? ReviewQueue.destinationLabel(newest))
        }
    }

    private struct RuleOwner: Hashable {
        let process: ProcessCondition
        let owner: OwnerCondition
        let direction: DirectionCondition
    }

    // MARK: Counts

    /// What a rule decides: a whole app, or one server.
    enum Unit: Hashable {
        case app(ProcessIdentity?)
        case server(String)
    }

    static func unit(of item: Item) -> Unit { item.server.map(Unit.server) ?? .app(item.app) }

    /// How many apps and servers, in the words the question and the result
    /// share: "3 apps", "4 servers" or "3 apps and 4 servers".
    struct Count: Equatable {
        var apps = 0
        var servers = 0

        init(_ units: some Sequence<Unit>) {
            for unit in units {
                if case .app = unit { apps += 1 } else { servers += 1 }
            }
        }

        var total: Int { apps + servers }

        /// - Parameter whole: the count this one is part of, for "2 of 3 apps".
        func text(of whole: Count? = nil) -> String {
            let limit = whole ?? self
            var parts: [String] = []
            if limit.apps > 0 {
                parts.append(whole != nil
                    ? String(localized: "\(apps) of \(limit.apps) apps", bundle: .module)
                    : apps == 1 ? String(localized: "1 app", bundle: .module)
                    : String(localized: "\(apps) apps", bundle: .module))
            }
            if limit.servers > 0 {
                parts.append(whole != nil
                    ? String(localized: "\(servers) of \(limit.servers) servers", bundle: .module)
                    : servers == 1 ? String(localized: "1 server", bundle: .module)
                    : String(localized: "\(servers) servers", bundle: .module))
            }
            return parts.formatted(.list(type: .and))
        }
    }

    var count: Count { Count(Set(items.map(Self.unit))) }
    public var appCount: Int { appNames.count }
    /// Every rule covers a whole app.
    public var isAppWide: Bool { items.allSatisfy { $0.server == nil } }

    // MARK: Words

    private var blocks: Bool { action == .deny }

    public var verb: String {
        blocks ? String(localized: "Block", bundle: .module) : String(localized: "Allow", bundle: .module)
    }

    /// The question, such as "Block 5 servers for 3 apps?".
    public var title: String {
        blocks ? String(localized: "Block \(subject)?", bundle: .module, comment: "The value is what to block, like “3 apps” or “5 servers for Slack”")
            : String(localized: "Allow \(subject)?", bundle: .module, comment: "The value is what to allow, like “3 apps” or “5 servers for Slack”")
    }

    /// "3 apps", "Slack", "5 servers for 3 apps", "5 servers for Slack" or
    /// "2 apps and 5 servers".
    var subject: String {
        let count = count
        if count.apps > 0 {
            return count.servers == 0 && appCount == 1 ? appNames[0] : count.text()
        }
        let apps = appCount == 1 ? appNames[0] : String(localized: "\(appCount) apps", bundle: .module)
        return String(localized: "\(count.text()) for \(apps)", bundle: .module, comment: "Like “5 servers for Slack” or “5 servers for 3 apps”")
    }

    /// What the rules cover, and which rows are left out.
    public var message: String {
        var parts = [coverage]
        if leftOut > 0 {
            parts.append(leftOut == 1
                ? String(localized: "1 selected row is left out, because no rule can cover it.", bundle: .module)
                : String(localized: "\(leftOut) selected rows are left out, because no rule can cover them.", bundle: .module))
        }
        if waiting > 0 {
            parts.append(waiting == 1
                ? String(localized: "1 selected row is left out, because its last rule isn’t applied yet.", bundle: .module)
                : String(localized: "\(waiting) selected rows are left out, because their last rules aren’t applied yet.", bundle: .module))
        }
        return parts.joined(separator: " ")
    }

    private var coverage: String {
        if isAppWide {
            let names = appCount <= 3 ? appNames.formatted(.list(type: .and)) : String(localized: "These apps", bundle: .module)
            return blocks ? String(localized: "\(names) won’t be able to connect to any server.", bundle: .module)
                : String(localized: "\(names) will be able to connect to any server.", bundle: .module)
        }
        if count.apps > 0 {
            return blocks
                ? String(localized: "Selected apps are blocked from every server. Selected servers are blocked only for the apps that used them.", bundle: .module)
                : String(localized: "Selected apps are allowed to connect to every server. Selected servers are allowed only for the apps that used them.", bundle: .module)
        }
        let app = appCount == 1 ? appNames[0] : String(localized: "Each app", bundle: .module)
        if items.contains(where: { $0.breadth == .thisDomain }) {
            return blocks ? String(localized: "\(app) will be blocked from the servers you selected and their subdomains.", bundle: .module)
                : String(localized: "\(app) will be able to connect to the servers you selected and their subdomains.", bundle: .module)
        }
        return blocks ? String(localized: "\(app) will be blocked from the servers you selected.", bundle: .module)
            : String(localized: "\(app) will be able to connect to the servers you selected.", bundle: .module)
    }
}

/// What a decision for several rows did, for the result line.
public struct MonitorBulkResult: Sendable, Equatable {
    /// From best to worst, so an app or server counts as its worst rule.
    public enum Outcome: Int, Sendable {
        /// The rules already decided it this way.
        case alreadyDecided
        case changed
        /// Another rule still decides it.
        case overridden
        /// A blocklist blocks it, which an ordinary Allow can't change.
        case onBlocklist
        /// Rift couldn't make a rule for it.
        case failed
    }

    /// One for each of the decision's items, in the same order.
    public var outcomes: [Outcome]

    public init(outcomes: [Outcome]) { self.outcomes = outcomes }

    public var hasChanges: Bool { outcomes.contains(.changed) }
    public var isComplete: Bool { outcomes.allSatisfy { $0 == .changed || $0 == .alreadyDecided } }

    public func message(for decision: MonitorBulkDecision) -> String {
        let blocks = decision.action == .deny
        let whole = decision.count
        if isComplete {
            return switch (hasChanges, blocks, whole.total > 1) {
            case (true, true, true): String(localized: "\(decision.subject) are now blocked.", bundle: .module)
            case (true, true, false): String(localized: "\(decision.subject) is now blocked.", bundle: .module)
            case (true, false, true): String(localized: "\(decision.subject) are now allowed.", bundle: .module)
            case (true, false, false): String(localized: "\(decision.subject) is now allowed.", bundle: .module)
            case (false, true, true): String(localized: "\(decision.subject) are already blocked.", bundle: .module)
            case (false, true, false): String(localized: "\(decision.subject) is already blocked.", bundle: .module)
            case (false, false, true): String(localized: "\(decision.subject) are already allowed.", bundle: .module)
            case (false, false, false): String(localized: "\(decision.subject) is already allowed.", bundle: .module)
            }
        }
        var worst: [MonitorBulkDecision.Unit: Outcome] = [:]
        for (item, outcome) in zip(decision.items, outcomes) {
            let unit = MonitorBulkDecision.unit(of: item)
            if let known = worst[unit], known.rawValue >= outcome.rawValue { continue }
            worst[unit] = outcome
        }
        func count(_ outcomes: Outcome...) -> MonitorBulkDecision.Count {
            .init(worst.filter { outcomes.contains($0.value) }.keys)
        }
        let done = count(.changed, .alreadyDecided)
        var parts = [
            !hasChanges && done.total == 0 ? String(localized: "Nothing changed.", bundle: .module)
                : blocks ? String(localized: "\(done.text(of: whole)) are now blocked.", bundle: .module)
                : String(localized: "\(done.text(of: whole)) are now allowed.", bundle: .module),
        ]
        let overridden = count(.overridden), listed = count(.onBlocklist), failed = count(.failed)
        if overridden.total > 0 { parts.append(String(localized: "Another rule still decides \(overridden.text()).", bundle: .module)) }
        if listed.total > 0 {
            parts.append(listed.total == 1
                ? String(localized: "A blocklist blocks \(listed.text()). To allow it, select only that row.", bundle: .module)
                : String(localized: "A blocklist blocks \(listed.text()). To allow them, select one row at a time.", bundle: .module))
        }
        if failed.total > 0 { parts.append(String(localized: "Rift couldn’t change \(failed.text()).", bundle: .module)) }
        return parts.joined(separator: " ")
    }
}
