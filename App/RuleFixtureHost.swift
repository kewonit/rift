#if DEBUG
import RiftControl
import RiftCore
import SwiftUI

/// Shows one rule sheet, or the rule inspector, with sample rules.
struct RuleFixtureHost: View {
    let session: AppSession
    let state: String
    @State private var model: RulesWorkspaceController
    private let snapshot = MonitorFixtureData.ruleWorkspaceSnapshot
    private let rows = RuleList(snapshot: MonitorFixtureData.ruleWorkspaceSnapshot).rows.map(\.value)

    init(session: AppSession, state: String) {
        self.session = session
        self.state = state
        _model = State(initialValue: RulesWorkspaceController(controlPlane: session.controlPlane, artworkStore: session.applicationArtwork))
    }

    var body: some View {
        Color(nsColor: .windowBackgroundColor)
            .frame(minWidth: 720, minHeight: 640)
            .inspector(isPresented: .constant(state.hasPrefix("inspector"))) {
                inspector.inspectorColumnWidth(300)
            }
            .sheet(isPresented: .constant(!state.hasPrefix("inspector"))) { sheet }
    }

    @ViewBuilder
    private var sheet: some View {
        switch state {
        case "bulk": RuleBulkEditSheet(rules: Array(snapshot.configuration.rules.prefix(3))) { _ in true }
        case "new-profile": RuleDefinitionEditorSheet(editor: .newProfile) { _, _, _ in true }
        case "profile":
            RuleDefinitionEditorSheet(editor: .profile(snapshot.configuration.profiles[0])) { _, _, _ in true }
        case "new-group": RuleDefinitionEditorSheet(editor: .newGroup) { _, _, _ in true }
        case "group":
            RuleDefinitionEditorSheet(editor: .group(snapshot.configuration.localGroups[0])) { _, _, _ in true }
        case "import-blocklist": RuleBlocklistImportSheet(model: model)
        case "edit": editor(rule("Google Chrome"))
        case "edit-advanced": editor(rule("Calendar"))
        default: editor(fields: newRule)
        }
    }

    /// A rule being typed in, for the states that need one.
    private var newRule: RuleEditorFields? {
        var fields = RuleEditorFields()
        fields.process = rule("Slack")?.process ?? slack
        switch state {
        case "filled":
            fields.serverKind = .domains
            fields.servers = "slack.com"
        case "invalid": fields.servers = "files.slack.com, slack,com:443"
        case "registry":
            fields.serverKind = .domains
            fields.servers = "co.uk"
        case "conflict", "conflict-part":
            fields.process = rule("Google Chrome")?.process ?? slack
            fields.action = .allow
            fields.servers = "www.google-analytics.com"
            if state == "conflict" { (fields.transport, fields.ports) = (.tcp, "443") }
        case "conflict-server":
            fields.process = rule("Spotify")?.process ?? slack
            fields.serverKind = .domains
            fields.servers = "spclient.wg.spotify.com"
            (fields.transport, fields.ports) = (.tcp, "443")
        case "exception":
            fields.action = .allow
            fields.servers = "securepubads.g.doubleclick.net"
            fields.priority = .aboveBlocklists
        case "duplicate":
            fields.process = rule("Spotify")?.process ?? slack
            fields.action = .allow
            fields.servers = "spclient.wg.spotify.com"
            fields.transport = .tcp
            fields.ports = "443"
        case "blocklist":
            fields.action = .allow
            fields.servers = "files.slack.com, securepubads.g.doubleclick.net"
        case "until":
            fields.serverKind = .any
            fields.duration = .until
        default: return nil
        }
        return fields
    }

    private var slack: ProcessCondition {
        MonitorFixtureData.rows.first?.event.flow.sourceAppIdentity.map(ProcessCondition.exact) ?? .anyProcess
    }

    private func rule(_ app: String) -> Rule? {
        snapshot.configuration.rules.first {
            applicationIdentity($0.process).map { MonitorQuery.identityLabel($0) } == app
        }
    }

    private func editor(_ rule: Rule? = nil, fields: RuleEditorFields? = nil) -> some View {
        let apps = Set(MonitorFixtureData.rows.compactMap(\.event.flow.sourceAppIdentity))
        return ManualRuleEditorView(
            initial: rule,
            identities: [RuleIdentityChoice(process: .anyProcess, permitsSystemOwner: false)]
                + apps.map { RuleIdentityChoice(process: .exact($0), permitsSystemOwner: false) },
            groups: snapshot.configuration.localGroups,
            profiles: snapshot.configuration.profiles,
            previewEnvironment: RulePreviewEnvironment(
                configuration: snapshot.configuration, samples: MonitorFixtureData.rows
            ),
            artworkStore: session.applicationArtwork,
            fields: fields
        ) { _ in false }
    }

    @ViewBuilder
    private var inspector: some View {
        switch state {
        case "inspector-none": RuleInspectorPlaceholder(selectedCount: 0)
        case "inspector-several": RuleInspectorPlaceholder(selectedCount: 3)
        default:
            if let row = inspectedRow {
                RuleInspectorView(
                    row: row,
                    groups: snapshot.configuration.localGroups,
                    profiles: snapshot.configuration.profiles,
                    blocklists: snapshot.configuration.blocklists,
                    artworkStore: session.applicationArtwork,
                    actions: !row.rule.flags.isDisjoint(with: [.sourceManaged, .protected]) ? nil : RuleInspectorActions(
                        edit: {}, setEnabled: { _ in }, makePermanent: {}, delete: {}
                    )
                )
            }
        }
    }

    private var inspectedRow: RuleRowViewValue? {
        switch state {
        case "inspector-blocklist":
            return rows.first { $0.rule.flags.contains(.sourceManaged) }
        case "inspector-servers", "inspector-protected":
            return uneditable
        case "inspector-temporary":
            return changed("Spotify", expiresAt: Date().addingTimeInterval(2_520))
        case "inspector-helper":
            guard let app = rule("Google Chrome")?.process.identities.first,
                  let code = try? SignedCodeIdentity(
                      teamIdentifier: "EQHXZ8M8AV", signingIdentifier: "com.google.Chrome.helper"
                  ) else { return nil }
            return changed("Google Chrome", process: .appViaHelper(app: app, helper: .developerID(code)))
        default:
            return rows.first { $0.rule.id == rule("Google Chrome")?.id }
        }
    }

    /// A blocklist rule with 40 servers, or a protected rule where nothing is
    /// ordinary.
    private var uneditable: RuleRowViewValue? {
        let isBlocklist = state == "inspector-servers"
        let names = (1...40).compactMap { try? DomainName("ads\($0).example.com") }
        guard let model = rows.first(where: { $0.rule.flags.contains(.sourceManaged) }),
              let made = try? Rule(
                  id: UUID(), lineageID: UUID(), revision: 1, action: .filter(isBlocklist ? .deny : .allow),
                  priority: isBlocklist ? .blocklistDeny : .high, process: isBlocklist ? .anyProcess : slack,
                  destination: isBlocklist ? .normalizedExactHostnameSet(names) : .anyEndpoint,
                  transportProtocol: .anySupportedProtocol, port: nil, direction: .bidirectional,
                  owner: isBlocklist ? .authorizedUser : .system,
                  flags: isBlocklist ? .sourceManaged : .protected,
                  reviewState: isBlocklist ? .reviewed : .unreviewed,
                  source: isBlocklist ? model.rule.source : .imported, createdAt: Date(), modifiedAt: Date()
              ) else { return nil }
        return RuleRowViewValue(rule: made, state: model.enforcementState, generation: model.generation, usage: model.usage)
    }

    private func changed(_ app: String, process: ProcessCondition? = nil, expiresAt: Date? = nil) -> RuleRowViewValue? {
        guard let rule = rule(app), let row = rows.first(where: { $0.id == rule.id }),
              let edited = try? RuleMutation.edited(
                  rule, action: rule.action, priority: rule.priority, process: process ?? rule.process,
                  destination: rule.destination, transport: rule.transportProtocol, port: rule.port,
                  direction: rule.direction, owner: rule.owner, profileID: rule.profileID,
                  localGroupID: rule.localGroupID, expiresAt: expiresAt, isEnabled: rule.isEnabled,
                  reviewState: rule.reviewState, note: rule.notes, now: Date()
              ) else { return nil }
        return RuleRowViewValue(
            rule: edited, state: row.enforcementState, generation: row.generation, usage: row.usage
        )
    }
}
#endif
