import Foundation
import RiftCore

/// The word in the Decision column: what happened, or what today's rules do
/// when that's different.
public enum MonitorDecisionWord: Sendable, Hashable, CaseIterable {
    case allowed
    case noRule
    case nowAllowed
    case someBlocked
    case nowBlocked
    case blocked

    public var title: String {
        switch self {
        case .allowed: String(localized: "Allowed", bundle: .module)
        case .noRule: String(localized: "No rule", bundle: .module)
        case .nowAllowed: String(localized: "Now allowed", bundle: .module, comment: "Blocked before. A rule allows it from now on.")
        case .someBlocked: String(localized: "Some blocked", bundle: .module)
        case .nowBlocked: String(localized: "Now blocked", bundle: .module, comment: "Allowed before. A rule blocks it from now on.")
        case .blocked: String(localized: "Blocked", bundle: .module)
        }
    }

    public var isBlocked: Bool { self == .blocked || self == .someBlocked || self == .nowBlocked }

    /// The order for sorting, least blocked first.
    var severity: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public init(aggregate: MonitorAggregate, coverage: MonitorRuleCoverage) {
        if coverage.currentAction == .deny, aggregate.denied < aggregate.flowCount { self = .nowBlocked; return }
        if coverage.currentAction == .allow, aggregate.denied > 0 { self = .nowAllowed; return }
        if aggregate.denied > 0 {
            self = aggregate.denied == aggregate.flowCount ? .blocked : .someBlocked
        } else {
            self = aggregate.unresolved > 0 && aggregate.allowed == 0 ? .noRule : .allowed
        }
    }
}

extension MonitorHierarchyNode {
    public var decisionWord: MonitorDecisionWord {
        MonitorDecisionWord(aggregate: aggregate, coverage: ruleCoverage)
    }

    /// What today's deciding rule does, or nil when no single rule decides.
    public var ruleWord: String? {
        switch ruleCoverage.currentAction {
        case .allow: String(localized: "Allow", bundle: .module)
        case .deny: String(localized: "Block", bundle: .module)
        case .ask: String(localized: "Ask", bundle: .module)
        case nil: nil
        }
    }

    /// The app's name as stored, for a row that shows its app in a column.
    public var appLabel: String {
        DisplaySanitizer.plainText(MonitorQuery.identityLabel(presentationIdentity))
    }
}

/// What happened to the selected connections and why, in one or two sentences.
public enum MonitorDecisionSentence {
    public static func text(
        rows: [MonitorEventRow],
        aggregate: MonitorAggregate,
        coverage: MonitorRuleCoverage
    ) -> String {
        let past = past(rows: rows, aggregate: aggregate, coverage: coverage)
        // The first sentence is about "it" when every connection has the same
        // reason, and counts them otherwise.
        let isPlural = Set(rows.map(\.event.causeSentence)).count > 1
        guard let future = future(aggregate: aggregate, coverage: coverage, isPlural: isPlural) else { return past }
        return "\(past) \(future)"
    }

    private static func past(
        rows: [MonitorEventRow],
        aggregate: MonitorAggregate,
        coverage: MonitorRuleCoverage
    ) -> String {
        let total = aggregate.flowCount
        let reasons = Set(rows.map(\.event.causeSentence))
        if reasons.count == 1, let reason = reasons.first {
            if coverage.decidedByBlocklist, aggregate.denied == total, rows.first?.event.cause == .rule {
                return String(localized: "A blocklist blocked it.", bundle: .module)
            }
            return reason
        }
        if aggregate.denied == total {
            return String(localized: "All \(total) connections were blocked.", bundle: .module)
        }
        if aggregate.denied > 0 {
            return String(localized: "\(aggregate.denied) of \(total) connections were blocked.", bundle: .module)
        }
        if aggregate.unresolved > 0 {
            return String(localized: "All \(total) connections were allowed, \(aggregate.unresolved) of them with no rule.", bundle: .module)
        }
        return String(localized: "All \(total) connections were allowed.", bundle: .module)
    }

    private static func future(
        aggregate: MonitorAggregate,
        coverage: MonitorRuleCoverage,
        isPlural: Bool
    ) -> String? {
        switch coverage.currentAction {
        case .deny where aggregate.denied < aggregate.flowCount:
            isPlural ? String(localized: "A rule blocks them from now on.", bundle: .module)
                : String(localized: "A rule blocks it from now on.", bundle: .module)
        case .allow where aggregate.denied > 0:
            isPlural ? String(localized: "A rule allows them from now on.", bundle: .module)
                : String(localized: "A rule allows it from now on.", bundle: .module)
        default: nil
        }
    }
}

/// The result line for Hide Connections Like This, which adds a rule for one
/// app and one server.
public enum MonitorHideText {
    public static func result(application: String, server: String, incoming: Bool) -> String {
        let hidden = incoming
            ? String(localized: "Connections from \(server) to \(application) are hidden from the Map and history.", bundle: .module, comment: "An address, then an app")
            : String(localized: "\(application)’s connections to \(server) are hidden from the Map and history.", bundle: .module, comment: "An app, then a server")
        return hidden + " " + String(localized: "They’re still filtered by your rules.", bundle: .module)
    }
}
