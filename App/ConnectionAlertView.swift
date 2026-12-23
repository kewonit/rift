import AppKit
import RiftControl
import RiftCore
import RiftIPC
import SwiftUI

/// Asks about one waiting connection, laid out like a macOS permission dialog:
/// the question, how long and how widely the answer applies, then Block and
/// Allow.
struct ConnectionAlertView: View {
    static let width: CGFloat = 440
    private static let iconSize: CGFloat = 48
    private static let margin: CGFloat = 20
    private static let iconGap: CGFloat = 14
    static var textWidth: CGFloat { width - 2 * margin - iconSize - iconGap }
    /// The screen's height without the title bar, so the buttons stay on it.
    private static var maximumHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 800) - 40 }

    let prompt: PromptRequest
    let others: [PromptRequest]
    let choose: (UUID) -> Void
    let controller: ControlPlaneController
    let artworkStore: ApplicationArtworkStore
    /// Settings can change the outcome, and with it the deadline, while the
    /// alert is open.
    @AppStorage(ConnectionAlertCountdown.blocksUnansweredKey) private var blocksUnanswered = false
    @State private var answer: ConnectionAlertAnswer
    @State private var showsDetails = false
    @State private var isExpired = false
    @State private var labelWidth: CGFloat = 0
    @FocusState private var typingNote: Bool

    init(
        prompt: PromptRequest,
        others: [PromptRequest] = [],
        choose: @escaping (UUID) -> Void = { _ in },
        controller: ControlPlaneController,
        artworkStore: ApplicationArtworkStore
    ) {
        self.prompt = prompt
        self.others = others
        self.choose = choose
        self.controller = controller
        self.artworkStore = artworkStore
        _answer = State(initialValue: ConnectionAlertAnswer(
            prompt: prompt, controller: controller, artworkStore: artworkStore
        ))
    }

    var body: some View {
        ConnectionAlertHeightLimit(maximum: Self.maximumHeight) { content }
            // Its own height, so a taller window can't open gaps between the controls.
            .fixedSize(horizontal: false, vertical: true)
            .modifier(ConnectionAlertAnnouncements(
                prompt: prompt, answered: answer.isAnswered,
                problem: answer.message.flatMap { $0.isProblem ? $0.text : nil }
            ))
            .task { await answer.start(prompt) }
            .task(id: prompt.application) { await answer.loadApplication(prompt.application) }
            .task(id: prompt.nonce) { await answer.loadFirstContact(prompt) }
            .task(id: prompt.nonce) {
                ConnectionAlertSpeech.announceOpening(question(ConnectionAlertPresentation.server(for: prompt)), prompt: prompt)
            }
            .task(id: answerDeadline) { await expire() }
#if DEBUG
            .task { await runFixtureSteps() }
#endif
    }

    // MARK: Parts

    private var content: some View {
        VStack(alignment: .leading, spacing: RiftDesign.Spacing.l) {
            HStack(alignment: .top, spacing: Self.iconGap) {
                ConnectionAlertIcon(
                    identity: prompt.application, artwork: answer.artwork?.image,
                    size: Self.iconSize, warned: prompt.isWarned
                )
                VStack(alignment: .leading, spacing: RiftDesign.Spacing.m) {
                    heading
                    ConnectionAlertForm(
                        prompt: prompt, answer: answer, sameAppWaiting: sameAppWaiting, labelWidth: $labelWidth
                    )
                    details
                    if let consequence {
                        ConnectionAlertHeightLimit(maximum: 104) {
                            ConnectionAlertScrolling {
                                Text(consequence).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    if let result = answer.message { message(result.text, isProblem: result.isProblem) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ConnectionAlertFooter {
                ConnectionAlertWaitingMenu(others: others, artworkStore: artworkStore, choose: choose)
                    .disabled(answer.isAnswered)
                status
                ConnectionAlertButtons(
                    warned: prompt.isWarned, typingNote: typingNote, answer: decide
                )
                .disabled(isExpired || answer.isAnswered || !answer.noteFits)
            }
        }
        .padding(Self.margin)
        .frame(width: Self.width)
        .background {
            ConnectionAlertChoiceKeys(
                typingNote: typingNote,
                setLifetime: answer.lastingAvailable(for: prompt) ? { answer.choices.lifetime = $0 } : nil,
                toggleDetails: { showsDetails.toggle() }
            )
            .disabled(isExpired || answer.isAnswered)
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: RiftDesign.Spacing.xs) {
            Text(question(ConnectionAlertPresentation.server(for: prompt).map(fitted)))
                .font(.headline)
                .accessibilityLabel(question(ConnectionAlertPresentation.server(for: prompt)))
                .accessibilityAddTraits(.isHeader)
                .help(ConnectionAlertPresentation.server(for: prompt) ?? "")
            ForEach(ConnectionAlertWarnings.warnings(for: prompt), id: \.self) { warning in
                Text(warning.message).accessibilityLabel("Warning: \(warning.message)")
            }
            // On one line if they fit, without breaking inside a sentence.
            if !identitySentences.isEmpty {
                ViewThatFits(in: .horizontal) {
                    Text(identitySentences.joined(separator: " ")).lineLimit(1)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(identitySentences, id: \.self) { Text($0) }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var details: some View {
        DisclosureGroup(isExpanded: $showsDetails) {
            ConnectionAlertHeightLimit(maximum: 360) {
                ConnectionAlertScrolling {
                    ConnectionAlertDetails(
                        prompt: prompt, answer: answer, controller: controller,
                        labelWidth: labelWidth, typingNote: $typingNote
                    )
                }
            }
        } label: {
            // macOS opens a disclosure only from its triangle.
            Text("Details").onTapGesture { showsDetails.toggle() }
        }
        .help("D")
    }

    /// The countdown, or the answer on its way in the same space.
    private var status: some View {
        ConnectionAlertCountdownText(prompt: prompt)
            .opacity(answer.isAnswered ? 0 : 1)
            .accessibilityHidden(answer.isAnswered)
            .overlay(alignment: .trailing) {
                if let sending = answer.sending {
                    HStack(spacing: RiftDesign.Spacing.s) {
                        ProgressView().controlSize(.small)
                        Text(sending == .deny ? "Blocking…" : "Allowing…")
                    }
                }
            }
    }

    private func message(_ text: String, isProblem: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: RiftDesign.Spacing.s) {
            if isProblem {
                Image(systemName: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .accessibilityHidden(true)
            }
            Text(text)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Wording

    private func question(_ server: String?) -> String {
        ConnectionAlertPresentation.question(
            application: answer.applicationName(for: prompt), server: server, direction: prompt.direction
        )
    }

    /// The server on one line of its own if it has to be, so a line never ends
    /// partway through a name and shows a different one.
    private func fitted(_ server: String) -> String {
        let attributes = [NSAttributedString.Key.font: NSFont.preferredFont(forTextStyle: .headline)]
        func fits(_ name: String) -> Bool {
            ("\(name)?" as NSString).size(withAttributes: attributes).width <= Self.textWidth
        }
        let shown = ConnectionAlertPresentation.fittedServer(server, fits: fits)
        return fits(shown) ? ConnectionAlertPresentation.unbroken(shown) : shown
    }

    private var identitySentences: [String] {
        [
            ConnectionAlertPresentation.signerSentence(for: prompt, signerName: answer.signerName),
            answer.isFirstContact ? prompt.contactDomain.map(HistoryFirstContact.sentence) : nil,
        ].compactMap { $0 }
    }

    private var consequence: String? {
        ConnectionAlertPresentation.developerSays(answer.developerExplanation(for: prompt)?.denyConsequences ?? [])
    }

    // MARK: Answering

    /// A lasting rule doesn't need these: the filter checks every waiting
    /// connection again when the rules change.
    private var sameAppWaiting: [PromptRequest] { prompt.sameApp(in: others) }

    private func decide(_ button: ConnectionAlertButton, press: ConnectionAlertPress) {
        answer.answer(button.action, to: prompt, sameApp: sameAppWaiting, press: press)
    }

    private var answerDeadline: Date {
        UnansweredAlertOutcome(prompt: prompt, blocksUnanswered: blocksUnanswered).answerDeadline(for: prompt)
    }

    private func expire() async {
        isExpired = false
        await Task.sleep(until: answerDeadline)
        guard !Task.isCancelled else { return }
        isExpired = true
        // The filter resolves the connection at the deadline. If that news
        // never arrives, clear the alert so it can't sit here with no way out.
        await Task.sleep(until: prompt.deadline.addingTimeInterval(2))
        guard !Task.isCancelled else { return }
        controller.removePendingPrompt(prompt.nonce)
    }

#if DEBUG
    private func runFixtureSteps() async {
        guard controller.isUIFixture else { return }
        // A window gives the keyboard to a text field that's there when it opens.
        try? await Task.sleep(for: .seconds(0.5))
        showsDetails = AlertFixture.opensDetails
        guard let action = AlertFixture.answer else { return }
        try? await Task.sleep(for: .seconds(1))
        answer.answer(action, to: prompt, sameApp: sameAppWaiting, press: .other)
    }
#endif
}

extension Task where Success == Never, Failure == Never {
    static func sleep(until date: Date) async {
        let wait = date.timeIntervalSinceNow
        if wait > 0 { try? await sleep(for: .seconds(wait)) }
    }
}
