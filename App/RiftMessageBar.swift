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
        .task(id: session.protectionStatus.isUsuallyBrief) { await noticeLateChanges() }
    }

    /// Waits before the problem line shows that changes aren't in effect yet.
    /// Otherwise it would appear and go with every change, and move the rows of
    /// a table while someone clicks them.
    private func noticeLateChanges() async {
        guard session.protectionStatus.isUsuallyBrief else {
            session.changesAreLate = false
            return
        }
        guard !session.changesAreLate else { return }
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled { session.changesAreLate = true }
    }
}

/// The line above every page except Status, shown only while something is
/// wrong or rules are paused. Status says the same thing in full.
struct RiftProblemBar: View {
    @Bindable var session: AppSession

    var body: some View {
        let status = session.protectionStatus
        if status.showsBanner, !status.isUsuallyBrief || session.changesAreLate, session.destination != .health {
            RiftMessageBar(message: status.title, detail: status.detail, kind: .problem) {
                Button((status.action ?? .showStatus).title) { session.perform(status.action ?? .showStatus) }
            }
            Divider()
        }
    }
}
