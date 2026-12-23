import RiftControl
import RiftCore
import SwiftUI

struct RuleInspectorActions {
    let edit: () -> Void
    let setEnabled: (Bool) -> Void
    let makePermanent: () -> Void
    let delete: () -> Void
}

/// Everything about the selected rule.
struct RuleInspectorView: View {
    let row: RuleRowViewValue
    let groups: [LocalRuleGroup]
    let profiles: [PolicyProfile]
    let blocklists: [BlocklistSource]
    let artworkStore: ApplicationArtworkStore
    /// Nil for rules that can't be changed here.
    var actions: RuleInspectorActions?
    @State private var names: [ProcessIdentity: String] = [:]
    @State private var showingServers = false
    @AppStorage("ruleInspectorShowsDetails") private var showingDetails = false

    private var rule: Rule { row.rule }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RiftDesign.Spacing.l) {
                header
                VStack(alignment: .leading, spacing: RiftDesign.Spacing.s) { facts }
                DisclosureGroup("Details", isExpanded: $showingDetails) {
                    VStack(alignment: .leading, spacing: RiftDesign.Spacing.s) { details }
                        .padding(.top, RiftDesign.Spacing.s)
                }
            }
            .labeledContentStyle(RiftInspectorRowStyle())
            .padding(RiftDesign.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: rule.process) { await loadNames() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: RiftDesign.Spacing.s) {
            HStack(spacing: RiftDesign.Spacing.s) {
                ApplicationIdentityIcon(
                    identity: applicationIdentity(rule.process),
                    fallbackSystemName: rule.process == .anyProcess ? "square.stack.3d.up" : "app.dashed",
                    size: 28,
                    artworkStore: artworkStore
                )
                // Without this, a new selection keeps the last rule's icon.
                .id(rule.process)
                Text(title).font(.headline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if let actions {
                Button("Edit…", action: actions.edit)
            } else if rule.flags.contains(.protected) {
                Text("This rule is protected and can’t be edited.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Facts

    @ViewBuilder
    private var facts: some View {
        LabeledContent("Status", value: row.effectiveState.label)
        LabeledContent("Action", value: row.actionLabel)
        LabeledContent("Server") { servers }
        LabeledContent("Port", value: rule.port?.text(rangeSeparator: "–") ?? String(localized: "Any port"))
        LabeledContent("Protocol", value: rule.transportProtocol.title)
        LabeledContent("Direction", value: rule.direction.title)
        if let priority { LabeledContent("Priority", value: priority) }
        if let account { LabeledContent("Account", value: account) }
        if let id = rule.profileID {
            LabeledContent("Profile", value: profiles.first { $0.id == id }?.name ?? String(localized: "Removed profile"))
        }
        if let id = rule.localGroupID {
            LabeledContent("Group", value: groups.first { $0.id == id }?.name ?? String(localized: "Removed group"))
        }
        if let expiresAt = rule.expiresAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                LabeledContent("Expires", value: Self.expiryLabel(expiresAt, now: context.date))
            }
            if let actions {
                HStack {
                    Spacer()
                    Button("Make Permanent", action: actions.makePermanent)
                }
            }
        }
        if let source { LabeledContent("Source", value: source) }
        if rule.reviewState != .reviewed { LabeledContent("Review", value: String(localized: "Needs review")) }
        LabeledContent("Times Used", value: row.usage.inWords)
        if let lastUsed { LabeledContent("Last Used", value: lastUsed) }
        if !rule.notes.isEmpty {
            VStack(alignment: .leading, spacing: RiftDesign.Spacing.xs) {
                Text("Note").foregroundStyle(.secondary)
                Text(rule.notes)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout)
        }
    }

    private static let shownServers = 8

    /// One server per line, shortened from the front.
    private var servers: some View {
        let names = RulePlainLanguage.servers(rule.destination)
        return VStack(alignment: .trailing, spacing: RiftDesign.Spacing.xxs) {
            ForEach(names.prefix(Self.shownServers), id: \.self) { name in
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .textSelection(.enabled)
                    .help(name)
            }
            if names.count > Self.shownServers {
                Button("Show All \(names.count)") { showingServers = true }
                    .controlSize(.small)
                    .popover(isPresented: $showingServers, arrowEdge: .leading) { RuleServerList(names: names) }
            }
        }
    }

    private var lastUsed: String? {
        if let date = row.usage.lastUsedAt { return date.formatted(date: .abbreviated, time: .shortened) }
        return row.usage.coverage == .complete ? String(localized: "Never") : nil
    }

    /// A countdown for the last hour, then the time it ends.
    static func expiryLabel(_ expiresAt: Date, now: Date) -> String {
        let remaining = Int(expiresAt.timeIntervalSince(now).rounded(.up))
        let date = expiresAt.formatted(date: .abbreviated, time: .shortened)
        guard remaining > 0 else { return String(localized: "Ended \(date)") }
        guard remaining <= 3_600 else { return date }
        let clock = "\(remaining / 60):\(String(format: "%02d", remaining % 60))"
        return String(localized: "In \(clock)", comment: "Time left on a rule, in minutes and seconds")
    }

    // MARK: Details

    @ViewBuilder
    private var details: some View {
        switch rule.process {
        case .anyProcess: EmptyView()
        case .exact(let identity): identityRows(identity)
        case .appViaHelper(let app, _): identityRows(app)
        }
        LabeledContent("Created", value: rule.createdAt.formatted(date: .abbreviated, time: .shortened))
        LabeledContent("Changed", value: rule.modifiedAt.formatted(date: .abbreviated, time: .shortened))
        LabeledContent("Revision", value: String(rule.revision))
        identifier("Rule ID", rule.id)
        if let id = rule.profileID { identifier("Profile ID", id) }
        if let id = rule.localGroupID { identifier("Group ID", id) }
        if case .appViaHelper(let app, let helper) = rule.process {
            RiftInspectorSection("Helper") { helperRows(helper, of: app) }
                .padding(.top, RiftDesign.Spacing.s)
        }
    }

    /// Most helpers are signed like their app, so only what differs is shown.
    @ViewBuilder
    private func helperRows(_ helper: ProcessIdentity, of app: ProcessIdentity) -> some View {
        if let own = helper.signedCode, let parent = app.signedCode, helper.signerKind == app.signerKind,
           own.teamIdentifier == parent.teamIdentifier {
            code("Signing ID", own.signingIdentifier)
        } else {
            identityRows(helper)
        }
    }

    private func identifier(_ label: LocalizedStringKey, _ id: UUID) -> some View {
        code(label, id.uuidString.lowercased())
    }

    /// A value too long to read, such as a hash. It can be copied whole.
    private func code(_ label: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(value)
        }
    }

    @ViewBuilder
    private func identityRows(_ identity: ProcessIdentity) -> some View {
        switch identity {
        case .applePlatform(let signed): signedRows(signed, by: "Apple")
        case .developerID(let signed): signedRows(signed, by: "Developer ID")
        case .appStore(let signed): signedRows(signed, by: "Mac App Store")
        case .otherSigner(let hash, let identifier):
            LabeledContent("Signature", value: String(localized: "Other developer"))
            code("Signing ID", identifier)
            code("Public-Key Hash", hash.description)
        case .adHoc(let hash):
            LabeledContent("Signature", value: String(localized: "Ad hoc"))
            code("Code Hash", hash.description)
        case .unsigned(let path, let hash):
            LabeledContent("Signature", value: String(localized: "Unsigned"))
            code("Path", path)
            code("File Hash", hash.description)
        }
    }

    @ViewBuilder
    private func signedRows(_ value: SignedCodeIdentity, by signer: String) -> some View {
        LabeledContent("Signature", value: signer)
        code("Signing ID", value.signingIdentifier)
        if let team = value.teamIdentifier { LabeledContent("Team ID", value: team) }
    }

    // These three are nil in the ordinary case, so the usual rule stays short.

    private var account: String? {
        // Blocklists apply to every account; see RuleApplicability.
        if rule.priority == .blocklistDeny { return String(localized: "Every account") }
        return switch rule.owner {
        case .authorizedUser: nil
        case .specificUser(let uid): String(localized: "User ID \(String(uid))")
        case .system: String(localized: "System processes")
        }
    }

    private var priority: String? {
        switch rule.priority {
        case .elevatedUser: RuleEditorFields.Priority.aboveBlocklists.title
        case .blocklistDeny: String(localized: "Blocklist")
        case .high: RuleEditorFields.Priority.high.title
        case .normal: nil
        }
    }

    private var source: String? {
        switch rule.source {
        case .manual: nil
        case .imported: String(localized: "Imported")
        case .feature(let identifier): String(localized: "Rift (\(identifier))")
        case .blocklist: blocklistName ?? String(localized: "Removed blocklist")
        }
    }

    // MARK: Names

    private var blocklistName: String? {
        guard case .blocklist(let id) = rule.source else { return nil }
        return blocklists.first { $0.id == id }?.name
    }

    private var title: String {
        rule.process == .anyProcess
            ? String(localized: "Any App") : RulePlainLanguage.application(rule.process, name: name)
    }

    private func name(of identity: ProcessIdentity) -> String {
        DisplaySanitizer.plainText(
            names[identity] ?? artworkStore.cachedArtworkIfAvailable(for: identity)?.displayName
                ?? MonitorQuery.identityLabel(identity)
        )
    }

    private func loadNames() async {
        for identity in rule.process.identities {
            let name = await artworkStore.artwork(for: identity)?.displayName
            guard !Task.isCancelled else { return }
            names[identity] = name
        }
    }
}

/// Every server of a rule that names more than the inspector shows.
private struct RuleServerList: View {
    let names: [String]

    var body: some View {
        List(names, id: \.self) { name in
            Text(name)
                .lineLimit(1)
                .truncationMode(.head)
                .textSelection(.enabled)
                .help(name)
        }
        .frame(width: 320, height: 360)
    }
}

/// Shown when the inspector can't show one rule.
struct RuleInspectorPlaceholder: View {
    let selectedCount: Int

    var body: some View {
        Text(selectedCount > 1 ? String(localized: "\(selectedCount) Rules Selected") : String(localized: "No Selection"))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension RuleUsageValue {
    /// "12", or "At least 12" when some history is missing.
    var inWords: String {
        let count = lowerBoundCount.formatted()
        if coverage == .complete { return count }
        return lowerBoundCount == 0 ? String(localized: "Unknown") : String(localized: "At least \(count)")
    }
}

extension ProcessCondition {
    /// The app, then its helper.
    var identities: [ProcessIdentity] {
        switch self {
        case .anyProcess: []
        case .exact(let identity): [identity]
        case .appViaHelper(let app, let helper): [app, helper]
        }
    }
}
