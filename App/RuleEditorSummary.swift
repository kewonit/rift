import RiftControl
import RiftCore
import SwiftUI

/// What the rule does, above the editor's buttons. A second line appears only
/// when something is wrong.
struct RuleEditorSummary: View {
    let sentence: String?
    let warning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: RiftDesign.Spacing.s) {
            if let sentence { Text(sentence).fixedSize(horizontal: false, vertical: true) }
            if let warning { RuleProblemLabel(warning) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension RuleConflict {
    /// Says which rule is in the way. `sentence` describes that rule, and
    /// `summary` the one in the editor.
    func message(
        for draft: ManualRuleDraft,
        summary: String,
        blocklists: (UUID) -> String?,
        sentence: (Rule) -> String
    ) -> String {
        func blocklist(_ rule: Rule) -> String? {
            guard case .blocklist(let id) = rule.source else { return nil }
            return DisplaySanitizer.plainText(blocklists(id) ?? String(localized: "Removed blocklist"))
        }
        switch self {
        case .duplicate(let rule):
            return sentence(rule) == summary
                ? String(localized: "Another rule already does this.")
                : String(localized: "Another rule already does this: \(sentence(rule))")
        case .overridden(let rule):
            if let name = blocklist(rule) {
                return exception(blocksOnlyOutgoing(rule, of: draft)
                    ? String(localized: "The blocklist “\(name)” blocks part of this.")
                    : String(localized: "The blocklist “\(name)” blocks this."), for: draft)
            }
            return String(localized: "Another rule wins over this one: \(sentence(rule))")
        case .partlyOverridden(let rule, let server?):
            if let name = blocklist(rule) {
                return exception(blocksOnlyOutgoing(rule, of: draft)
                    ? String(localized: "The blocklist “\(name)” blocks part of this.")
                    : String(localized: "The blocklist “\(name)” blocks \(server)."), for: draft)
            }
            return switch rule.action {
            case .filter(.allow): String(localized: "Another rule allows \(server).")
            case .filter(.deny): String(localized: "Another rule blocks \(server).")
            case .filter(.ask): String(localized: "Another rule asks about \(server).")
            default: String(localized: "Another rule decides for \(server).")
            }
        case .partlyOverridden(let rule, nil):
            if let name = blocklist(rule) {
                return exception(String(localized: "The blocklist “\(name)” blocks part of this."), for: draft)
            }
            return String(localized: "Another rule decides for part of this: \(sentence(rule))")
        }
    }

    /// For an incoming connection, a rule's address is this Mac's own, so a
    /// blocklist's address can't block it.
    private func blocksOnlyOutgoing(_ rule: Rule, of draft: ManualRuleDraft) -> Bool {
        guard case .ipSet = rule.destination else { return false }
        return draft.direction == .bidirectional
    }

    private func exception(_ blocked: String, for draft: ManualRuleDraft) -> String {
        guard draft.canGoAboveBlocklists else { return blocked }
        return String(localized: "\(blocked) To allow it, set Priority to Above Blocklists.")
    }
}

private extension ManualRuleDraft {
    var canGoAboveBlocklists: Bool {
        (try? Rule.validatePriorityScope(
            action: action, priority: .elevatedUser, process: process, destination: destination
        )) != nil
    }
}

extension RuleEditorProblem {
    var message: String {
        switch self {
        case .noServer: String(localized: "Enter a server name or address.")
        case .invalidServer(let name): String(localized: "“\(name)” isn’t a server name or IP address.")
        case .mixedServers: String(localized: "Enter either names or IP addresses, not both.")
        case .tooManyServers: String(localized: "Enter up to \(PolicyLimits.maximumDestinationMembers) servers.")
        case .someSubdomains: String(localized: "Start every name with *. or none of them.")
        case .subdomainsNeedNames: String(localized: "IP addresses don’t have subdomains.")
        case .subdomainsUnavailable: String(localized: "Rift can’t check subdomains, because its list of domains didn’t load.")
        case .wholeRegistry(let name): String(localized: "\(name) covers every domain under it. Enter one domain, like example.co.uk.")
        case .incomingNames: String(localized: "Server names work only for outgoing connections.")
        case .expired: String(localized: "Choose a time in the future.")
        case .invalidPort: String(localized: "Enter a port, a range, or a list, such as 80, 443, 8000-8080.")
        case .tooManyPorts: String(localized: "Enter up to \(PortRange.maximumRanges) ports or ranges.")
        case .portListNeedsFilter: String(localized: "To use a list of ports, turn on or update the network filter.")
        case .noteTooLong: String(localized: "Use \(PolicyLimits.maximumNotesScalars) characters or fewer.")
        case .unavailableApp: String(localized: "Choose another app.")
        case .systemAccount: String(localized: "This app has no system processes.")
        case .highPriorityNeedsFilter: String(localized: "To use high priority, turn on or update the network filter.")
        case .exceptionNeedsApp: String(localized: "To go above blocklists, choose one app.")
        case .exceptionNeedsServers: String(localized: "To go above blocklists, enter exact names or addresses.")
        case .exceptionOnlyAllows: String(localized: "A selected rule goes above blocklists, so it can only allow.")
        }
    }
}
