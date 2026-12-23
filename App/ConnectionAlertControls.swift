import AppKit
import RiftControl
import RiftCore
import RiftIPC
import SwiftUI

/// The app's icon, or the caution icon with the app's icon on it, as the
/// system does for a critical alert.
struct ConnectionAlertIcon: View {
    let identity: ProcessIdentity?
    let artwork: NSImage?
    let size: CGFloat
    let warned: Bool

    var body: some View {
        Group {
            if warned {
                icon(NSImage(named: NSImage.cautionName), size: size)
                    .overlay(alignment: .bottomTrailing) { icon(application, size: size / 2) }
            } else {
                icon(application, size: size)
            }
        }
        .accessibilityHidden(true)
    }

    private var application: NSImage? {
        // A command-line tool has no icon of its own.
        if case .unsigned(let path, _) = identity, !path.contains(".app/") {
            return NSWorkspace.shared.icon(for: .unixExecutable)
        }
        return artwork ?? NSWorkspace.shared.icon(for: .applicationBundle)
    }

    private func icon(_ image: NSImage?, size: CGFloat) -> some View {
        Image(nsImage: image ?? NSImage()).resizable().interpolation(.high)
            .scaledToFit().frame(width: size, height: size)
    }
}

/// How long to remember the answer and what it covers. Both are always there,
/// so the alert keeps its size.
struct ConnectionAlertForm: View {
    let prompt: PromptRequest
    @Bindable var answer: ConnectionAlertAnswer
    let sameAppWaiting: [PromptRequest]
    /// The width of the widest label, so Details can line up with this form.
    @Binding var labelWidth: CGFloat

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
                            Text($0.menuTitle(
                                domain: prompt.registeredDomain?.ascii, incoming: prompt.direction == .incoming
                            )).tag($0)
                        }
                    }
                    .disabled(lifetime == .once)
                }
            }
            .disabled(answer.isAnswered)
            if prompt.needsSystemConfirmation {
                Toggle("Create a rule for this system process and all users", isOn: $answer.systemConfirmed)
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

/// Block and Allow. Return presses the default button, Esc blocks, and ⌘A and
/// ⌘B work even while the note is being typed.
struct ConnectionAlertButtons: View {
    let warned: Bool
    let typingNote: Bool
    let answer: (ConnectionAlertButton, _ fromKey: Bool) -> Void

    var body: some View {
        HStack(spacing: RiftDesign.Spacing.s) {
            ForEach(ConnectionAlertButton.allCases, id: \.self) { button in
                Button { press(button) } label: { Text(button.title).frame(minWidth: 36) }
                    .keyboardShortcut(shortcut(for: button))
                    .help(button.keys(warned: warned))
            }
        }
        .background { otherKeys }
    }

    private func press(_ button: ConnectionAlertButton) {
        answer(button, NSApp.currentEvent?.type == .keyDown)
    }

    /// Return on the button it presses, which makes that the default button.
    private func shortcut(for button: ConnectionAlertButton) -> KeyboardShortcut? {
        ConnectionAlertKey.return.button(warned: warned, typingNote: typingNote) == button ? .defaultAction : nil
    }

    /// A button takes one shortcut, so invisible ones hold the rest.
    private var otherKeys: some View {
        ZStack {
            key(.escape, .cancelAction)
            key(.commandA, KeyboardShortcut("a"))
            key(.commandB, KeyboardShortcut("b"))
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func key(_ key: ConnectionAlertKey, _ shortcut: KeyboardShortcut) -> some View {
        if let button = key.button(warned: warned, typingNote: typingNote) {
            Button(button.title) { answer(button, true) }.keyboardShortcut(shortcut)
        }
    }
}

/// Single keys that choose how long the answer lasts and open the details, as
/// in other firewalls. They're off while the note is being typed.
struct ConnectionAlertChoiceKeys: View {
    static let lifetimeKeys: [(key: Character, lifetime: AlertLifetime)] = [
        ("o", .once), ("5", .fiveMinutes), ("h", .oneHour), ("f", .permanent),
    ]
    static let help = String(
        localized: "O only this time, 5 five minutes, H one hour, F always",
        comment: "The letters are the keys to press, so they stay O, 5, H and F in every language"
    )

    let typingNote: Bool
    /// Nil while a lasting answer isn't on offer.
    let setLifetime: ((AlertLifetime) -> Void)?
    let toggleDetails: () -> Void

    var body: some View {
        ZStack {
            ForEach(Self.lifetimeKeys, id: \.key) { item in
                Button(item.lifetime.menuTitle) { setLifetime?(item.lifetime) }
                    .keyboardShortcut(KeyEquivalent(item.key), modifiers: [])
                    .disabled(setLifetime == nil)
            }
            Button("Details", action: toggleDetails).keyboardShortcut("d", modifiers: [])
        }
        .disabled(typingNote)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

/// "3 more waiting", as a menu to answer another waiting connection first. It
/// keeps its place when nothing else is waiting, so the buttons don't move when
/// something is.
struct ConnectionAlertWaitingMenu: View {
    let others: [PromptRequest]
    let artworkStore: ApplicationArtworkStore
    let choose: (UUID) -> Void
    @State private var names: [ProcessIdentity: String] = [:]

    var body: some View {
        Menu(ConnectionAlertPresentation.moreWaitingLabel(max(1, others.count)) ?? "") {
            Section("Answer Another") {
                ForEach(others, id: \.nonce) { prompt in
                    Button(title(for: prompt)) { choose(prompt.nonce) }
                }
            }
        }
        .monospacedDigit()
        .controlSize(.small)
        .fixedSize()
        .opacity(others.isEmpty ? 0 : 1)
        .disabled(others.isEmpty)
        .accessibilityHidden(others.isEmpty)
        .help("Answer another connection first")
        .task(id: others.map(\.application)) {
            for identity in Set(others.compactMap(\.application)) where names[identity] == nil {
                names[identity] = await artworkStore.artwork(for: identity)?.displayName
            }
        }
    }

    private func title(for prompt: PromptRequest) -> String {
        ConnectionAlertPresentation.waitingTitle(
            application: ConnectionAlertPresentation.applicationName(
                resolved: prompt.application.flatMap { names[$0] }, identity: prompt.application
            ),
            server: ConnectionAlertPresentation.server(for: prompt).map { ServerName.shortened($0, maximumLength: 40) },
            direction: prompt.direction
        )
    }
}

/// The menu on the left, then the countdown and the buttons on the right. The
/// countdown moves above the buttons where a translation needs the room.
struct ConnectionAlertFooter: Layout {
    private static let menuGap: CGFloat = 8
    private static let buttonGap: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = Sizes(subviews)
        let width = proposal.width ?? sizes.row
        let height = sizes.row <= width
            ? max(sizes.controls, sizes.countdown.height)
            : sizes.countdown.height + Self.buttonGap + sizes.controls
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = Sizes(subviews)
        let middle = bounds.maxY - sizes.controls / 2
        subviews[0].place(at: CGPoint(x: bounds.minX, y: middle), anchor: .leading, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: middle), anchor: .trailing, proposal: .unspecified)
        if sizes.row <= bounds.width {
            let end = bounds.maxX - sizes.buttons.width - Self.buttonGap
            subviews[1].place(at: CGPoint(x: end, y: middle), anchor: .trailing, proposal: .unspecified)
        } else {
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing, proposal: .unspecified)
        }
    }

    private struct Sizes {
        let menu, countdown, buttons: CGSize

        init(_ subviews: Subviews) {
            menu = subviews[0].sizeThatFits(.unspecified)
            countdown = subviews[1].sizeThatFits(.unspecified)
            buttons = subviews[2].sizeThatFits(.unspecified)
        }

        var row: CGFloat { menu.width + menuGap + countdown.width + buttonGap + buttons.width }
        var controls: CGFloat { max(menu.height, buttons.height) }
    }
}
