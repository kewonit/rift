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
    static var opensSettings: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-fixture-settings") || settingsSection != nil
    }
    static var showsAlert: Bool { ProcessInfo.processInfo.arguments.contains("--ui-fixture-alert") }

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

    private static func value(after option: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: option), arguments.indices.contains(flag + 1) else { return nil }
        return arguments[flag + 1].lowercased()
    }

    static var showsSetupQuestion: Bool { value(after: "--ui-fixture-status") == "setup-question" }
    static var isLocked: Bool { ProcessInfo.processInfo.arguments.contains("--ui-fixture-locked") }

    /// The menu to pop open from the menu bar menu, such as `menu`,
    /// `profile` or `blocked/blocked`.
    static var openStatusMenu: String? { value(after: "--ui-fixture-open-menu") }

    /// A menu bar command to run once, for the alerts it shows.
    static var statusMenuCommand: StatusMenu.Command? {
        switch value(after: "--ui-fixture-menu-command") {
        case "pause": .setMode(.filterOff)
        case "block": .setMode(.silentDeny)
        case "quit": .quit
        case "allow": MonitorFixtureData.rows.first { $0.event.outcome == .blocked }.map { .allowForFiveMinutes($0.id) }
        default: nil
        }
    }

    static var settingsSection: SettingsSection? {
        switch value(after: "--ui-fixture-settings-pane") {
        case "general": .general
        case "alerts": .alerts
        case "history": .history
        case "profiles": .policies
        case "networks": .networks
        case "advanced": .advanced
        default: nil
        }
    }

    /// Shortly before launch, or long before with a filter that went quiet.
    static let lastConnectionSeen = Date().addingTimeInterval(
        value(after: "--ui-fixture-status") == "silent" ? -FilterLiveness.silenceThreshold - 120 : -4
    )

    /// Shows one status instead of Preview, for reviewing how each state reads.
    static var statusInputs: ProtectionInputs? {
        guard let name = value(after: "--ui-fixture-status") else {
            return MonitorFixtureData.scenario == .healthSetup ? ProtectionInputs(lifecycle: .notInstalled) : nil
        }
        var healthy = ProtectionInputs(
            lifecycle: .enabled, controller: .connected(.ready), filterServiceConfirmed: true,
            hasActivePolicy: true, desiredKnown: true, rulesMatchDesired: true, mode: .silentAllow
        )
        switch name {
        case "cannot-filter": return ProtectionInputs(buildCanFilter: false)
        case "unreadable":
            return ProtectionInputs(lifecycle: .enabled, hasActivePolicy: true, configurationUnreadable: true)
        case "setup": return ProtectionInputs(lifecycle: .notInstalled)
        case "installing":
            return ProtectionInputs(lifecycle: .activating, lifecycleTitle: "Installing the network filter…")
        case "approval": return ProtectionInputs(lifecycle: .awaitingApproval)
        case "off": return ProtectionInputs(lifecycle: .disabled)
        case "off-in-settings": return ProtectionInputs(lifecycle: .disabled, isOffInSystemSettings: true)
        case "problem":
            return ProtectionInputs(lifecycle: .failed(message: "macOS couldn’t turn on the filter."))
        case "denied":
            return ProtectionInputs(lifecycle: .denied(message: "macOS didn’t allow the filter."))
        case "silent": healthy.filterSilent = true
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
    private let prompt = AlertFixtureHost.samplePrompts(count: 1, deadline: Date().addingTimeInterval(3_600)).first

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let prompt {
                ConnectionAlertView(
                    prompt: prompt, controller: session.controlPlane, artworkStore: session.applicationArtwork
                )
            }
        }
        .frame(minWidth: 640, minHeight: 560)
    }

    static func samplePrompts(count: Int, deadline: Date) -> [PromptRequest] {
        MonitorFixtureData.rows
            .filter { $0.event.flow.remoteEndpoint != nil }
            .prefix(count)
            .enumerated()
            .map { AlertFixture.prompt($1, deadline: deadline, isFirst: $0 == 0) }
    }
}

/// The alert states `--ui-fixture-alert-case` can show.
enum AlertFixture {
    enum Case: String {
        case normal
        case firstContact = "first-contact"
        case unsigned, helper, international, unidentified
        case longDomain = "long-domain"
        case lookalike, address, incoming, system, developer, profile
        case developerLong = "developer-long"
        case crowded
        case sameApp = "same-app"
        case blocks
    }

    static var current: Case {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-fixture-alert-warning") { return .unsigned }
        return value(after: "--ui-fixture-alert-case").flatMap(Case.init) ?? .normal
    }

    static var opensDetails: Bool { ProcessInfo.processInfo.arguments.contains("--ui-fixture-alert-details") }
    static var minimizes: Bool { ProcessInfo.processInfo.arguments.contains("--ui-fixture-alert-minimize") }
    /// Draws the panel's controls as if it had the keyboard, which it doesn't take.
    static var looksActive: Bool { ProcessInfo.processInfo.arguments.contains("--ui-fixture-alert-active") }
    /// A screen height to fit the alert in, in place of the real one.
    static var screenHeight: CGFloat? {
        value(after: "--ui-fixture-alert-screen-height").flatMap(Double.init).map { CGFloat($0) }
    }
    /// The button to press shortly after the alert appears.
    static var answer: FilterAction? {
        switch value(after: "--ui-fixture-alert-answer") {
        case "allow": .allow
        case "block": .deny
        default: nil
        }
    }

    static var isFirstContact: Bool { current == .firstContact }

    static func signerName(for identity: ProcessIdentity) -> String? {
        guard case .developerID(let code) = identity else { return nil }
        return ["BQR82RBBHL": "Slack Technologies, Inc.", "EQHXZ8M8AV": "Google LLC"][code.teamIdentifier ?? ""]
    }

    static var developerPolicy: InternetAccessPolicy? {
        if current == .developerLong || current == .crowded { return longDeveloperPolicy }
        guard current == .developer else { return nil }
        return try? .decode(Data("""
            {"ApplicationDescription": "Slack is a messaging app.", "Connections": [{
                "Host": "*.slack.com", "Purpose": "Slack keeps this connection open to receive messages.",
                "DenyConsequences": "If you deny this connection, you won’t receive new messages."}]}
            """.utf8))
    }

    /// Long text with a mark that reverses what follows, to show that every
    /// word fits and nothing is disguised.
    private static var longDeveloperPolicy: InternetAccessPolicy? {
        let long = String(repeating: "Without it, messages, calls and files stop arriving until you open Slack again. ", count: 7)
        let domain = current == .crowded ? "my-secure-account-verification-center.co.uk" : "slack.com"
        let connections = ["*.\(domain)", "w*.\(domain)"].enumerated().map { index, host in
            [
                "Host": host, "Purpose": "Purpose \(index + 1). " + long,
                "DenyConsequences": "Consequence \(index + 1), \u{202E}not reversed. " + long,
            ]
        }
        let policy: [String: Any] = ["ApplicationDescription": "Slack is a messaging app.", "Connections": connections]
        return (try? JSONSerialization.data(withJSONObject: policy)).flatMap { try? .decode($0) }
    }

    static func activeProfile() throws -> PolicyProfile? {
        current == .profile ? MonitorFixtureData.ruleWorkspaceSnapshot.configuration.profiles.first : nil
    }

    /// The sample connection, changed to show the current case. Only the
    /// first one changes, except that `same-app` gives them all one app.
    static func prompt(_ row: MonitorEventRow, deadline: Date, isFirst: Bool) -> PromptRequest {
        let flow = row.event.flow
        var app = flow.sourceAppIdentity
        var helper = flow.sourceProcessIdentity
        var host = flow.remoteEndpoint?.hostname
        var direction = TrafficDirection.outgoing
        var owner = flow.owner
        var processes = row.event.processes
        let digest = try? CodeDigest(hex: String(repeating: "ab", count: 32), expectedByteCount: 32)
        switch current {
        case .unsigned where isFirst:
            app = digest.map { .unsigned(normalizedPath: "/usr/local/bin/sync-tool", fileHash: $0) }
            helper = app
            processes = nil
        case .helper where isFirst:
            let path = "/Applications/Slack.app/Contents/Helpers/updater"
            helper = digest.map { .unsigned(normalizedPath: path, fileHash: $0) }
            processes = FlowProcessDetails(
                process: ObservedProcess(processID: 512, executablePath: path), app: processes?.process
            )
        case .international where isFirst: host = try? DomainName("www.xn--pple-43d.com")
        case .unidentified where isFirst: (app, helper, processes) = (nil, nil, nil)
        case .lookalike where isFirst:
            host = try? DomainName("accounts.google.com.sign-in.security-check.evil-site.ru")
        case .longDomain where isFirst, .crowded where isFirst: host = try? DomainName("www.my-secure-account-verification-center.co.uk")
        case .address where isFirst: host = nil
        case .incoming where isFirst: direction = .incoming
        case .system where isFirst: owner = .system
        case .sameApp:
            app = MonitorFixtureData.rows.first?.event.flow.sourceAppIdentity
            helper = app
        default: break
        }
        let endpoint = flow.remoteEndpoint.map {
            Endpoint(
                address: $0.address, port: $0.port, hostname: host,
                hostnameCoverage: host == nil ? .absent : .observed, classes: $0.classes,
                interfaceSnapshotGeneration: $0.interfaceSnapshotGeneration
            )
        }
        return PromptRequest(
            nonce: UUID(), providerEpoch: row.event.providerEpoch, lineageID: UUID(), generation: 1,
            flowID: flow.flowID, observedAt: Date(), deadline: deadline, owner: owner,
            appIdentity: app, processIdentity: helper, direction: direction,
            transportProtocol: flow.transportProtocol, endpoint: endpoint,
            winningRuleID: nil, affectingRuleIDs: [],
            unansweredAction: current == .blocks ? .deny : .allow,
            processes: processes
        )
    }

    private static func value(after flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}
#endif
