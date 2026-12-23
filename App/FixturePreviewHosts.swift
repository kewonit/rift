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
