import RiftControl
import SwiftUI

/// One line across the page with something to say and what to do about it.
/// Every page uses it for problems, results and locked settings.
struct RiftMessageBar<Actions: View>: View {
    enum Kind { case information, problem }

    let message: String
    var detail: String?
    var kind: Kind = .information
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: RiftDesign.Spacing.s) {
            if kind == .problem {
                Image(systemName: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .accessibilityHidden(true)
            }
            Text(message)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .help(detail ?? "")
            Spacer(minLength: RiftDesign.Spacing.s)
            actions.controlSize(.small)
        }
        .padding(.horizontal, RiftDesign.Spacing.m)
        .padding(.vertical, RiftDesign.Spacing.xs + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityHint(detail ?? "")
    }
}

extension View {
    /// Adds the lines every page shows: problems and locked settings above the
    /// content, and the last action's result below it. Apply it to a page's
    /// content inside its inspector. Around the inspector, the system lays
    /// out a table's header as if the lines weren't there and covers it.
    func riftPage() -> some View { modifier(RiftPageModifier()) }
}

private struct RiftPageModifier: ViewModifier {
    @Environment(AppSession.self) private var session

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            RiftProblemBar(session: session)
            ConfigurationLockBanner()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            ActionResultBar(session: session)
        }
    }
}

/// The line above every page except Status, shown only while something is
/// wrong or rules are paused. Status says the same thing in full.
struct RiftProblemBar: View {
    @Bindable var session: AppSession

    var body: some View {
        let status = session.protectionStatus
        if status.showsBanner, session.destination != .health {
            RiftMessageBar(message: status.title, detail: status.detail, kind: .problem) {
                Button((status.action ?? .showStatus).title) { perform(status.action ?? .showStatus) }
            }
            Divider()
        }
    }

    private func perform(_ action: ProtectionStatus.Action) {
        switch action {
        case .openSystemSettings: session.lifecycle?.openSystemSettings()
        case .resumeRules: session.resumeRules()
        case .setUp, .showStatus, .reviewWaiting: session.destination = .health
        }
    }
}
