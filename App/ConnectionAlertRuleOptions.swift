import AppKit
import RiftControl
import RiftIPC
import SwiftUI

/// How long to remember the answer and what it covers. Both are always there,
/// so the alert keeps its size.
struct ConnectionAlertForm: View {
    let prompt: PromptRequest
    @Bindable var answer: ConnectionAlertAnswer
    let sameAppWaiting: [PromptRequest]
    /// The width of the widest label, so Details can line up with this form.
    @Binding var labelWidth: CGFloat
    /// The space around a pop-up button's title.
    private static let popUpInsets: CGFloat = 38

    private var lastingAvailable: Bool { answer.lastingAvailable(for: prompt) }
    private var lifetime: AlertLifetime { answer.lifetime(for: prompt) }

    var body: some View {
        VStack(alignment: .leading, spacing: RiftDesign.Spacing.s) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: RiftDesign.Spacing.s, verticalSpacing: RiftDesign.Spacing.s) {
                row("Remember:") {
                    Picker("Remember", selection: Binding(get: { lifetime }, set: { answer.choices.lifetime = $0 })) {
                        ForEach(AlertLifetime.allCases) { Text($0.menuTitle).tag($0) }
                    }
                    .disabled(!lastingAvailable)
                    .help(ConnectionAlertChoiceKeys.help)
                }
                row("Apply to:") {
                    Picker("Apply To", selection: Binding(
                        get: { answer.destination(for: prompt) }, set: { answer.choices.destination = $0 }
                    )) {
                        ForEach(AlertDestinationChoice.offered(domainAvailable: prompt.registeredDomain != nil)) {
                            Text(title($0)).tag($0)
                        }
                    }
                    .disabled(lifetime == .once)
                }
            }
            .disabled(answer.isAnswered)
            if answer.destination(for: prompt) == .domain, let domain = prompt.registeredDomain?.ascii,
               !fits(AlertDestinationChoice.domain.menuTitle(domain: domain, incoming: false)) {
                Text(domain)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, labelWidth + RiftDesign.Spacing.s)
            }
            if prompt.needsSystemConfirmation {
                Toggle("Create a rule for this system process and every account", isOn: $answer.systemConfirmed)
                    .disabled(answer.isAnswered || ConfigurationLock.shared.isLocked)
            }
            if !sameAppWaiting.isEmpty {
                let count = sameAppWaiting.count
                Toggle(
                    count == 1 ? "Also answer 1 other connection from this app"
                        : "Also answer \(count) other connections from this app",
                    isOn: $answer.answersSameApp
                )
                .disabled(answer.isAnswered || lifetime != .once)
            }
            if let hint = ConnectionAlertPresentation.lastingChoiceHint(
                hasIdentity: prompt.application != nil, hasEndpoint: prompt.endpoint != nil,
                configurationLocked: ConfigurationLock.shared.isLocked
            ) {
                Text(hint).fixedSize(horizontal: false, vertical: true)
            } else if answer.activeProfile == .failed {
                HStack(alignment: .firstTextBaseline) {
                    Text("Rift couldn’t read the active profile, so it can’t remember your answer.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try Again") { Task { await answer.loadActiveProfile(prompt) } }
                        .controlSize(.small)
                        .disabled(answer.isAnswered)
                }
            }
        }
    }

    private func title(_ choice: AlertDestinationChoice) -> String {
        let incoming = prompt.direction == .incoming
        let title = choice.menuTitle(domain: prompt.registeredDomain?.ascii, incoming: incoming)
        return fits(title) ? title : choice.menuTitle(domain: nil, incoming: incoming)
    }

    /// Whether a pop-up button shows the whole title. It would cut a long
    /// domain at its end.
    private func fits(_ title: String) -> Bool {
        let room = ConnectionAlertView.textWidth - labelWidth - RiftDesign.Spacing.s - Self.popUpInsets
        let font = NSFont.preferredFont(forTextStyle: .body)
        return (title as NSString).size(withAttributes: [.font: font]).width <= room
    }

    private func row(_ title: LocalizedStringKey, @ViewBuilder picker: () -> some View) -> some View {
        GridRow {
            Text(title).fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { labelWidth = max(labelWidth, $0) }
                .gridColumnAlignment(.trailing).accessibilityHidden(true)
            picker().labelsHidden().modifier(ConnectionAlertWidePopUp())
        }
    }
}

/// Gives pop-up buttons in a column the same width.
struct ConnectionAlertWidePopUp: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.buttonSizing(.flexible)
        } else {
            content.frame(maxWidth: .infinity)
        }
    }
}
