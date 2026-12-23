#if DEBUG
import AppKit
import RiftControl
import RiftCore
import RiftIPC
import SwiftUI

/// Debug-only launch options for reviewing surfaces that are hard to reach
/// in a preview: a starting page, the Settings window, and a connection alert.
enum FixturePreviewOptions {
    static var initialPage: AppDestination? {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-fixture-review") { return .review }
        guard let flag = arguments.firstIndex(of: "--ui-fixture-page"),
              arguments.indices.contains(flag + 1) else { return nil }
        switch arguments[flag + 1].lowercased() {
        case "rules": return .rules
        case "review": return .review
        case "status", "health": return .health
        case "map": return .liveMap
        default: return nil
        }
    }

    static var opensOnMonitor: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-fixture-monitor")
    }
    /// The external display, when asked for and connected.
    static var monitor: NSScreen? {
        opensOnMonitor ? NSScreen.screens.dropFirst().first : nil
    }
    static var usesMinimumSize: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-fixture-min-size")
    }
    static var selectsConnection: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-fixture-select")
    }
    static var opensSettings: Bool { ProcessInfo.processInfo.arguments.contains("--ui-fixture-settings") }
    static var showsAlert: Bool { ProcessInfo.processInfo.arguments.contains("--ui-fixture-alert") }
    static var alertHasWarning: Bool { ProcessInfo.processInfo.arguments.contains("--ui-fixture-alert-warning") }

    /// Blocks the first connection through the real action path, and undoes it
    /// a few seconds later with `undo`.
    static var sampleRuleAction: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--ui-fixture-apply-rule"),
              arguments.indices.contains(flag + 1) else { return nil }
        return arguments[flag + 1]
    }

    /// Starts the Map narrowed to one country, as if its marker was clicked.
    static var sampleCountry: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--ui-fixture-country"),
              arguments.indices.contains(flag + 1) else { return nil }
        return arguments[flag + 1]
    }

    static var opensRuleEditor: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-fixture-rule-editor")
    }

    /// One rule sheet or inspector to show by itself.
    static var ruleState: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--ui-fixture-rule"),
              arguments.indices.contains(flag + 1) else { return nil }
        return arguments[flag + 1]
    }

    /// How many alerts to show in the real panel, with a real 30 second deadline.
    static var panelPromptCount: Int? {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-fixture-alert-queue") { return 3 }
        return arguments.contains("--ui-fixture-alert-panel") ? 1 : nil
    }

    static var showsSetupQuestion: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--ui-fixture-status"),
              arguments.indices.contains(flag + 1) else { return false }
        return arguments[flag + 1] == "setup-question"
    }

    /// Shows one status instead of Preview, for reviewing how each state reads.
    static var statusInputs: ProtectionInputs? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--ui-fixture-status"),
              arguments.indices.contains(flag + 1) else { return nil }
        var healthy = ProtectionInputs(
            lifecycle: .enabled, controller: .connected(.ready), filterServiceConfirmed: true,
            hasActivePolicy: true, desiredKnown: true, rulesMatchDesired: true, mode: .silentAllow
        )
        switch arguments[flag + 1].lowercased() {
        case "cannot-filter": return ProtectionInputs(buildCanFilter: false)
        case "unreadable":
            return ProtectionInputs(lifecycle: .enabled, hasActivePolicy: true, configurationUnreadable: true)
        case "setup": return ProtectionInputs(lifecycle: .notInstalled)
        case "installing":
            return ProtectionInputs(lifecycle: .activating, lifecycleTitle: "Installing the network filter…")
        case "approval": return ProtectionInputs(lifecycle: .awaitingApproval)
        case "off": return ProtectionInputs(lifecycle: .disabled)
        case "problem":
            return ProtectionInputs(lifecycle: .failed(message: "macOS couldn’t turn on the filter."))
        case "connecting": return ProtectionInputs(lifecycle: .enabled)
        case "unreachable": return ProtectionInputs(lifecycle: .enabled, controller: .unreachable)
        case "allowing":
            return ProtectionInputs(lifecycle: .enabled, controller: .connected(.degradedNoPolicy))
        case "at-risk":
            healthy.controller = .connected(.degradedPersistence)
        case "not-current":
            healthy.rulesMatchDesired = false
        case "waiting": healthy.waitingPrompts = 2
        case "ask": healthy.mode = .alert
        case "block": healthy.mode = .silentDeny
        case "paused": healthy.mode = .filterOff
        case "watch", "setup-question": break
        default: return nil
        }
        return healthy
    }

}

/// Shows one rule sheet, or the rule inspector, with sample rules.
struct RuleFixtureHost: View {
    let session: AppSession
    let state: String
    @State private var model: RulesWorkspaceController
    private let snapshot = MonitorFixtureData.ruleWorkspaceSnapshot
    private let rows = MonitorFixtureData.ruleRows(filter: .all, search: "")

    init(session: AppSession, state: String) {
        self.session = session
        self.state = state
        _model = State(initialValue: RulesWorkspaceController(controlPlane: session.controlPlane))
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

/// Shows the connection alert in an ordinary window with a sample request.
struct AlertFixtureHost: View {
    @Bindable var session: AppSession

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let prompt = Self.samplePrompts(count: 1, deadline: Date().addingTimeInterval(3_600)).first {
                ConnectionAlertView(
                    prompt: FixturePreviewOptions.alertHasWarning ? Self.unsigned(prompt) : prompt,
                    controller: session.controlPlane,
                    artworkStore: session.applicationArtwork
                )
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: RiftDesign.Radius.panel, style: .continuous))
                .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
            }
        }
        .frame(minWidth: 640, minHeight: 560)
    }

    /// The same alert, for an unsigned command-line tool.
    private static func unsigned(_ prompt: PromptRequest) -> PromptRequest {
        guard let hash = try? CodeDigest(hex: String(repeating: "ab", count: 32), expectedByteCount: 32) else { return prompt }
        let tool = ProcessIdentity.unsigned(normalizedPath: "/usr/local/bin/sync-tool", fileHash: hash)
        return PromptRequest(
            nonce: prompt.nonce, providerEpoch: prompt.providerEpoch, lineageID: prompt.lineageID,
            generation: prompt.generation, flowID: prompt.flowID, observedAt: prompt.observedAt,
            deadline: prompt.deadline, owner: prompt.owner, appIdentity: tool, processIdentity: tool,
            direction: prompt.direction, transportProtocol: prompt.transportProtocol, endpoint: prompt.endpoint,
            winningRuleID: nil, affectingRuleIDs: []
        )
    }

    static func samplePrompts(count: Int, deadline: Date) -> [PromptRequest] {
        MonitorFixtureData.rows
            .filter { $0.event.flow.remoteEndpoint != nil }
            .prefix(count)
            .map { row in
                let flow = row.event.flow
                return PromptRequest(
                    nonce: UUID(), providerEpoch: row.event.providerEpoch,
                    lineageID: UUID(), generation: 1, flowID: flow.flowID,
                    observedAt: Date(), deadline: deadline,
                    owner: flow.owner, appIdentity: flow.sourceAppIdentity,
                    processIdentity: flow.sourceProcessIdentity, direction: .outgoing,
                    transportProtocol: flow.transportProtocol, endpoint: flow.remoteEndpoint,
                    winningRuleID: nil, affectingRuleIDs: [], processes: row.event.processes
                )
            }
    }
}
#endif
