import Foundation
import RiftCore

/// Allow or Block for several rows at once: what each row's rule covers, and
/// the words that ask for confirmation.
public struct MonitorBulkDecision: Sendable, Identifiable {
    /// One rule, made from the newest connection it covers.
    public struct Item: Sendable {
        public let row: MonitorEventRow
        public let breadth: MonitorRuleBreadth
        let connections: Int
    }

    public let id = UUID()
    public let action: FilterAction
    public let items: [Item]
    /// Selected rows that no rule can stand for, such as a country.
    public let leftOut: Int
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
        let nodes = MonitorSelectionResolver.withoutNested(nodes)
        let decided = nodes.map { Self.items(kind: $0.kind, rows: rows($0), suffixes: suffixes) }
        self.init(
            action: action, items: decided.flatMap { $0 },
            leftOut: decided.filter(\.isEmpty).count, name: name
        )
    }

    public init?(action: FilterAction, items: [Item], leftOut: Int = 0, name: (MonitorEventRow) -> String) {
        guard !items.isEmpty else { return nil }
        self.action = action
        self.items = items
        self.leftOut = leftOut
        var seen: Set<ProcessIdentity?> = []
        appNames = items.compactMap { item in
            let flow = item.row.event.flow
            return seen.insert(flow.sourceAppIdentity ?? flow.sourceProcessIdentity).inserted ? name(item.row) : nil
        }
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
            return Item(row: newest, breadth: breadth, connections: members.count)
        }
    }

    private struct RuleOwner: Hashable {
        let process: ProcessCondition
        let owner: OwnerCondition
        let direction: DirectionCondition
    }

    public var appCount: Int { appNames.count }
    public var connectionCount: Int { items.reduce(0) { $0 + $1.connections } }
    /// Every rule covers a whole app.
    public var isAppWide: Bool { items.allSatisfy { $0.breadth == .allDestinations } }

    // MARK: Words

    private var blocks: Bool { action == .deny }

    public var verb: String {
        blocks ? String(localized: "Block", bundle: .module) : String(localized: "Allow", bundle: .module)
    }

    /// The question, such as "Block 5 connections from 3 apps?".
    public var title: String {
        blocks ? String(localized: "Block \(subject)?", bundle: .module, comment: "The value is what to block, like “3 apps” or “5 connections from Slack”")
            : String(localized: "Allow \(subject)?", bundle: .module, comment: "The value is what to allow, like “3 apps” or “5 connections from Slack”")
    }

    /// "3 apps", "Slack", "5 connections from 3 apps" or "5 connections from Slack".
    var subject: String {
        let apps = appCount == 1 ? appNames[0] : String(localized: "\(appCount) apps", bundle: .module)
        if isAppWide { return apps }
        let count = connectionCount
        return count == 1
            ? String(localized: "1 connection from \(apps)", bundle: .module, comment: "The value is an app, or a count like “3 apps”")
            : String(localized: "\(count) connections from \(apps)", bundle: .module, comment: "The second value is an app, or a count like “3 apps”")
    }

    /// What the rules cover, and which rows are left out.
    public var message: String {
        guard leftOut > 0 else { return coverage }
        let rest = leftOut == 1
            ? String(localized: "1 selected row is left out, because no rule can cover it.", bundle: .module)
            : String(localized: "\(leftOut) selected rows are left out, because no rule can cover them.", bundle: .module)
        return "\(coverage) \(rest)"
    }

    private var coverage: String {
        if isAppWide {
            let names = appCount <= 3 ? appNames.formatted(.list(type: .and)) : String(localized: "These apps", bundle: .module)
            return blocks ? String(localized: "\(names) won’t be able to connect to any server.", bundle: .module)
                : String(localized: "\(names) will be able to connect to any server.", bundle: .module)
        }
        if items.contains(where: { $0.breadth == .allDestinations }) {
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
    /// Rules that were added or changed.
    public var changed = 0
    /// Rows the rules already decided this way.
    public var alreadyDecided = 0
    /// Rows another rule still decides.
    public var overridden = 0
    /// Rows a blocklist blocks, which an ordinary Allow can't change.
    public var onBlocklist = 0
    /// Rows Rift couldn't make a rule for.
    public var failed = 0

    public init() {}

    public var total: Int { changed + alreadyDecided + overridden + onBlocklist + failed }
    public var isComplete: Bool { overridden + onBlocklist + failed == 0 }

    public func message(for decision: MonitorBulkDecision) -> String {
        let blocks = decision.action == .deny
        if isComplete, changed == 0 {
            return blocks ? String(localized: "These are already blocked.", bundle: .module)
                : String(localized: "These are already allowed.", bundle: .module)
        }
        if isComplete {
            let isPlural = decision.isAppWide ? decision.appCount > 1 : decision.connectionCount > 1
            return switch (blocks, isPlural) {
            case (true, true): String(localized: "\(decision.subject) are now blocked.", bundle: .module)
            case (true, false): String(localized: "\(decision.subject) is now blocked.", bundle: .module)
            case (false, true): String(localized: "\(decision.subject) are now allowed.", bundle: .module)
            case (false, false): String(localized: "\(decision.subject) is now allowed.", bundle: .module)
            }
        }
        let done = changed + alreadyDecided
        var parts = [
            done == 0 ? String(localized: "Nothing changed.", bundle: .module)
                : blocks ? String(localized: "\(done) of \(total) are now blocked.", bundle: .module)
                : String(localized: "\(done) of \(total) are now allowed.", bundle: .module),
        ]
        if overridden > 0 { parts.append(String(localized: "Another rule still decides \(overridden).", bundle: .module)) }
        if onBlocklist > 0 {
            parts.append(String(localized: "A blocklist blocks \(onBlocklist). To allow them, select one at a time.", bundle: .module))
        }
        if failed > 0 { parts.append(String(localized: "Rift couldn’t change \(failed).", bundle: .module)) }
        return parts.joined(separator: " ")
    }
}
