import RiftControl
import RiftCore
import SwiftUI

/// The rule fields most people never need.
struct RuleEditorAdvancedSection: View {
    @Binding var fields: RuleEditorFields
    let problem: RuleEditorProblem?
    let permitsSystem: Bool
    let profiles: [PolicyProfile]
    let groups: [LocalRuleGroup]

    var body: some View {
        TextField("Port:", text: $fields.ports, prompt: Text("Any port"))
            .help("A port, a range, or a list, such as 80, 443, 8000-8080")
        message(.port)
        Picker("Protocol:", selection: $fields.transport) {
            ForEach([ProtocolCondition.anySupportedProtocol, .tcp, .udp], id: \.self) { Text($0.title).tag($0) }
        }
        Picker("Profile:", selection: $fields.profileID) {
            Text("All profiles").tag(UUID?.none)
            ForEach(profiles) { Text($0.name).tag(Optional($0.id)) }
        }
        Picker("Group:", selection: $fields.groupID) {
            Text("No group").tag(UUID?.none)
            ForEach(groups) { Text($0.name).tag(Optional($0.id)) }
        }
        Picker("Priority:", selection: $fields.priority) {
            ForEach(priorities, id: \.self) { Text($0.title).tag($0) }
        }
        .help("High wins over every normal rule. Blocklists win over both, except for a rule above blocklists.")
        message(.priority)
        Picker("Account:", selection: $fields.owner) {
            Text("Your account").tag(OwnerCondition.authorizedUser)
            if case .specificUser(let uid) = fields.owner {
                Text("User ID \(String(uid))").tag(fields.owner)
            }
            if permitsSystem || fields.owner == .system {
                Text("System processes").tag(OwnerCondition.system)
            }
        }
        .help("System rules apply no matter who is logged in")
        message(.account)
        Toggle("Rule is on", isOn: $fields.isEnabled)
        Toggle("Reviewed", isOn: $fields.isReviewed)
        TextField("Note:", text: $fields.note, axis: .vertical)
            .lineLimit(1...4)
        message(.note)
    }

    /// Only a rule that allows can go above a blocklist.
    private var priorities: [RuleEditorFields.Priority] {
        RuleEditorFields.Priority.allCases.filter { $0 != .aboveBlocklists || fields.action == .allow }
    }

    @ViewBuilder
    private func message(_ field: RuleEditorProblem.Field) -> some View {
        if let problem, problem.field == field { RuleProblemLabel(problem.message) }
    }
}

/// Whether the running filter speaks protocol 1.4, so the rule editors can
/// offer what only it applies, such as port lists. True where there's no
/// filter to ask, as in previews.
private struct FilterSupportsExtendedRulesKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var filterSupportsExtendedRules: Bool {
        get { self[FilterSupportsExtendedRulesKey.self] }
        set { self[FilterSupportsExtendedRulesKey.self] = newValue }
    }
}
