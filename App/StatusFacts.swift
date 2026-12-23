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
                    // Approval has two ways forward. The first is above.
                    if case .denied? = session.lifecycle?.state, session.lifecycle?.shouldOfferRetry == true {
                        Button("Try Again") { session.lifecycle?.retrySetup() }
                    }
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
            }
            // With the filter off, an old time would look like it still works.
            if status.filter == .on {
                LabeledContent("Last connection seen") {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(LastConnectionSeen.text(at: lastSeen, now: context.date, isRecording: isRecording))
                            .monospacedDigit()
                    }
                }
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
