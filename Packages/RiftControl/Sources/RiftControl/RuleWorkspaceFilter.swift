import RiftCore
import Foundation

/// The choices in the Show menu above the Rules table.
public enum RuleListFilter: String, CaseIterable, Sendable, Identifiable {
    case all, allow, block, temporary, needsReview
    case active, expired, incoming, ask, notify, hide
    case recentlyChanged, recentlyUsed, unused, redundant

    public var id: String { rawValue }

    /// The choices above the menu's divider.
    public static let common: [RuleListFilter] = [.all, .allow, .block, .temporary, .needsReview]
    public static let others: [RuleListFilter] = allCases.filter { !common.contains($0) }

    /// How far back Recently Changed and Recently Used go.
    public static let recentInterval: TimeInterval = 7 * 86_400

    public var title: String {
        switch self {
        case .all: String(localized: "All Rules", bundle: .module)
        case .allow: String(localized: "Allow", bundle: .module)
        case .block: String(localized: "Block", bundle: .module)
        case .temporary: String(localized: "Temporary", bundle: .module)
        case .needsReview: String(localized: "Needs Review", bundle: .module)
        case .active: String(localized: "Active", bundle: .module)
        case .expired: String(localized: "Expired", bundle: .module)
        case .incoming: String(localized: "Incoming", bundle: .module)
        case .ask: String(localized: "Ask", bundle: .module)
        case .notify: String(localized: "Notify", bundle: .module)
        case .hide: String(localized: "Hide", bundle: .module)
        case .recentlyChanged: String(localized: "Recently Changed", bundle: .module)
        case .recentlyUsed: String(localized: "Recently Used", bundle: .module)
        case .unused: String(localized: "Unused", bundle: .module)
        case .redundant: String(localized: "Redundant", bundle: .module)
        }
    }

    /// The order that makes sense for the filter, until a header is clicked.
    var sort: RuleListSort? {
        switch self {
        case .recentlyChanged: RuleListSort(.changed, order: .reverse)
        case .recentlyUsed: RuleListSort(.lastUsed, order: .reverse)
        default: nil
        }
    }

    /// `redundant` is what `RuleRedundancy` found. It's only needed for that
    /// filter, because finding it takes a while in a long list.
    func includes(_ row: RuleListRow, redundant: Set<UUID>, now: Date) -> Bool {
        let rule = row.rule
        return switch self {
        case .all: true
        case .allow: rule.action == .filter(.allow)
        case .block: rule.action == .filter(.deny)
        case .ask: rule.action == .filter(.ask)
        case .notify: rule.action == .notification(.notify)
        case .hide: rule.action == .privacy(.hide)
        case .temporary: rule.expiresAt != nil
        case .needsReview: rule.reviewState == .unreviewed
        case .active: row.state(at: now).isInEffect
        case .expired: rule.expiresAt.map { $0 <= now } ?? false
        case .incoming: rule.direction != .outgoing
        case .recentlyChanged: rule.modifiedAt > now.addingTimeInterval(-Self.recentInterval)
        case .recentlyUsed:
            row.value.usage.lastUsedAt.map { $0 > now.addingTimeInterval(-Self.recentInterval) } ?? false
        // Only complete counts can show that a rule was never used.
        case .unused: row.value.usage.lowerBoundCount == 0 && row.value.usage.coverage == .complete
        case .redundant: redundant.contains(row.id)
        }
    }
}

/// The rules the sidebar selection holds.
public enum RuleCollectionFilter: Sendable, Hashable {
    case all
    case profile(UUID)
    case localGroup(UUID)
    case blocklist(UUID)

    public func includes(_ rule: Rule) -> Bool {
        switch self {
        case .all: true
        case .profile(let id): rule.profileID == id
        case .localGroup(let id): rule.localGroupID == id
        case .blocklist(let id): rule.source == .blocklist(sourceID: id)
        }
    }
}

extension RuleEffectiveState {
    /// Nothing about the rule itself keeps it from applying.
    var isInEffect: Bool {
        switch self {
        case .active, .waitingForFilter, .notApplied: true
        case .off, .otherProfile, .groupOff, .expired: false
        }
    }
}
