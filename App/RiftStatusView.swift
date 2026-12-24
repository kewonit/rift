import RiftControl
import SwiftUI

/// The Status page: what Rift is doing, what to do about a problem, and a few
/// facts. It explains itself only while something is wrong.
struct RiftHealthView: View {
    @Bindable var session: AppSession
    @AppStorage("riftSetupChoiceMade") private var setupChoiceMade = false
    @State private var ruleCounts: (rules: Int, blocklists: Int)?

    private var status: ProtectionStatus { session.protectionStatus }

    var body: some View {
        Form {
            Section { StatusHeader(session: session) }
            if showsSetupChoice {
                SetupChoiceSection(session: session) { setupChoiceMade = true }
            }
            if status.state == .configurationUnreadable {
                ConfigurationRecoverySection(session: session)
            }
            if status.state != .preview {
                StatusFactsSection(session: session, ruleCounts: ruleCounts)
            }
            StatusProblemsSection(session: session)
        }
        .formStyle(.grouped)
        .riftPage()
        .navigationTitle("Status")
        .task(id: session.controlPlane.ruleChanges.revision) {
#if DEBUG
            if session.isUIFixture {
                let configuration = MonitorFixtureData.ruleWorkspaceSnapshot.configuration
                ruleCounts = (configuration.rules.count, configuration.blocklists.count)
                return
            }
#endif
            ruleCounts = await session.controlPlane.ruleCounts()
        }
    }

    private var showsSetupChoice: Bool {
#if DEBUG
        if session.isUIFixture { return FixturePreviewOptions.showsSetupQuestion && !setupChoiceMade }
#endif
        return SetupChoice.shouldAsk(
            status: status, ruleCount: ruleCounts?.rules, alreadyAnswered: setupChoiceMade
        )
    }
}

/// The state in one sentence, with the one thing to do about it.
private struct StatusHeader: View {
    let session: AppSession

    private var status: ProtectionStatus { session.protectionStatus }
    private var lifecycle: FilterLifecycleController? { session.lifecycle }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: RiftDesign.Spacing.s) {
            symbol
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: RiftDesign.Spacing.xxs) {
                Text(status.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if let explanation {
                    Text(explanation)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: RiftDesign.Spacing.m)
            button
        }
    }

    @ViewBuilder
    private var symbol: some View {
        if status.tone == .attention, !isWaiting {
            Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
        } else {
            Image(systemName: status.filledSymbolName).foregroundStyle(.secondary)
        }
    }

    /// Connections waiting for an answer need the person, but nothing's wrong.
    private var isWaiting: Bool {
        if case .waiting = status.state { true } else { false }
    }

    /// Nothing while Rift does what the person chose.
    private var explanation: String? {
        if let lifecycle, case .savingFilterConfiguration = lifecycle.state { return lifecycle.guidance }
        return switch status.state {
        case .active(.filterOff): status.detail
        case .active, .waiting: nil
        default: status.detail
        }
    }

    @ViewBuilder
    private var button: some View {
        switch status.action {
        case .setUp:
            Button("Install Filter") { lifecycle?.installAndEnable() }
                .disabled(lifecycle?.operationInProgress == true)
        case .turnOnFilter:
            Button(lifecycle?.retryTitle ?? ProtectionStatus.Action.turnOnFilter.title) { session.perform(.turnOnFilter) }
                .disabled(lifecycle?.operationInProgress == true)
        case .showStatus:
            // This is the page it would show, so only a retry helps here.
            if status.state == .lifecycleProblem, lifecycle?.shouldOfferRetry ?? true {
                Button(lifecycle?.retryTitle ?? ProtectionStatus.Action.tryAgain.title) { lifecycle?.retrySetup() }
            }
        case .openSystemSettings, .tryAgain, .reviewWaiting, .resumeRules:
            if let action = status.action { Button(action.title) { session.perform(action) } }
        case nil:
            if status.state == .settingUp || status.state == .checking { ProgressView().controlSize(.small) }
        }
    }
}
