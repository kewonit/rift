import RiftControl
import RiftCore
import SwiftUI

/// The facts on the Status page. Until the filter is installed there's only
/// one, because the mode and rules don't apply to anything yet.
struct StatusFactsSection: View {
    let session: AppSession
    let ruleCounts: (rules: Int, blocklists: Int)?

    private var status: ProtectionStatus { session.protectionStatus }
    private var controller: ControlPlaneController { session.controlPlane }

    var body: some View {
        Section {
            LabeledContent("Filter") {
                HStack(spacing: RiftDesign.Spacing.s) {
                    Text(status.filter.title)
                    filterButtons
                }
            }
            if status.filter.isInstalled {
                if let mode = session.modeInUse { LabeledContent("Mode", value: mode.displayName) }
                // While rules are paused, the sentence above and the mode say so.
                if status.state != .active(.filterOff) {
                    LabeledContent("Rules", value: status.rulesDetail(
                        ruleCount: ruleCounts?.rules, blocklistCount: ruleCounts?.blocklists
                    ))
                }
                LabeledContent("Last connection seen") {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(LastConnectionSeen.text(at: lastSeen, now: context.date, isRecording: isRecording))
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    /// Approval has two ways forward, so the second one is here.
    @ViewBuilder
    private var filterButtons: some View {
        if case .denied? = session.lifecycle?.state, session.lifecycle?.shouldOfferRetry == true {
            Button("Try Again") { session.lifecycle?.retrySetup() }
        }
        if status.filter == .on || status.filter == .off {
            UninstallFilterButton(controlPlane: controller, lifecycle: session.lifecycle, title: "Uninstall…") {
                controller.actionResults.post($0, tone: .failure)
            }
        }
    }

    private var lastSeen: Date? {
#if DEBUG
        if session.isUIFixture { return FixturePreviewOptions.lastConnectionSeen }
#endif
        return controller.lastFlowEventAt
    }

    /// Whether connections reach the app, as `FilterLivenessMonitor` decides it.
    private var isRecording: Bool {
        session.isUIFixture || controller.persistentHistoryEnabled || controller.desiredActivitySubscription.mode != .off
    }
}

/// Rows for trouble outside the filter. Usually there are none.
struct StatusProblemsSection: View {
    let session: AppSession

    var body: some View {
        let rows = problems
        if !rows.isEmpty {
            Section {
                ForEach(rows, id: \.self) { text in
                    HStack(alignment: .firstTextBaseline, spacing: RiftDesign.Spacing.s) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .symbolRenderingMode(.multicolor)
                            .accessibilityHidden(true)
                        Text(text).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var problems: [String] {
        var rows: [String] = []
        // The page already says so, with a way to restore a backup.
        if let issue = session.controlPlane.startupIssue, session.protectionStatus.state != .configurationUnreadable {
            rows.append(issue)
        }
        if session.controlPlane.lostEventCount > 0 {
            rows.append(String(localized: "Some activity wasn’t recorded while Rift was unavailable."))
        }
        if NetworkMapStore.shared.loadFailed {
            rows.append(String(localized: "The Map can’t show undersea cables, because their data didn’t load."))
        }
        return rows
    }
}

/// Removes the filter, from Status or Settings › Advanced. Rift first makes
/// sure no connection stays blocked without it.
struct UninstallFilterButton: View {
    let controlPlane: ControlPlaneController
    let lifecycle: FilterLifecycleController?
    let title: LocalizedStringKey
    let report: (String) -> Void
    @State private var isConfirming = false
    @State private var isPreparing = false

    var body: some View {
        Button(title) { isConfirming = true }
            .disabled(isPreparing || lifecycle?.operationInProgress == true)
            .alert("Uninstall the filter?", isPresented: $isConfirming) {
                Button("Uninstall", role: .destructive, action: uninstall)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("All connections will be allowed. Your rules stay on this Mac.")
            }
    }

    private func uninstall() {
        guard let lifecycle else { return }
        isPreparing = true
        Task { @MainActor in
            let prepared = await controlPlane.prepareForUninstall()
            isPreparing = false
            guard prepared else {
                report(String(localized: "The filter wasn’t removed, because Rift couldn’t confirm that all connections would be allowed. Try again."))
                return
            }
            lifecycle.uninstall()
        }
    }
}

extension AppSession {
    /// The mode in effect, or the chosen one while the filter can't confirm
    /// it. Nil when Rift can't tell.
    var modeInUse: OperationMode? {
        switch protectionStatus.state {
        case .active(let mode): mode
        case .configurationUnreadable, .modeUnknown: nil
        default: controlPlane.currentMode == .degradedFallback ? nil : controlPlane.currentMode
        }
    }
}
