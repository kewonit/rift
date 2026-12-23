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
    private static var textWidth: CGFloat { width - 2 * margin - iconSize - iconGap }

    let prompt: PromptRequest
    let others: [PromptRequest]
    let choose: (UUID) -> Void
    let controller: ControlPlaneController
    let artworkStore: ApplicationArtworkStore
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
                    if let consequence { message(consequence) }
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
        // Its own height, so a taller window can't open gaps between the controls.
        .fixedSize(horizontal: false, vertical: true)
        .background {
            ConnectionAlertChoiceKeys(
                typingNote: typingNote,
                setLifetime: answer.lastingAvailable(for: prompt) ? { answer.choices.lifetime = $0 } : nil,
                toggleDetails: { showsDetails.toggle() }
            )
            .disabled(isExpired || answer.isAnswered)
        }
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
        .task(id: prompt.deadline) { await expire() }
#if DEBUG
        .task { await runFixtureSteps() }
#endif
    }

    // MARK: Parts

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
            ConnectionAlertDetails(
                prompt: prompt, answer: answer, controller: controller,
                labelWidth: labelWidth, typingNote: $typingNote
            )
        } label: {
            // macOS opens a disclosure only from its triangle.
            Text("Details").onTapGesture { showsDetails.toggle() }
        }
        .help("D")
    }

    private var status: some View {
        ZStack(alignment: .trailing) {
            // Keeps the row the same width while the time runs down.
            Text(outcome.countdownLabel(remaining: 59)).hidden()
            if let sending = answer.sending {
                HStack(spacing: RiftDesign.Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text(sending == .deny ? "Blocking…" : "Allowing…")
                }
            } else if !answer.isDelivered {
                ConnectionAlertCountdownText(prompt: prompt)
            }
        }
        .monospacedDigit()
        .fixedSize()
    }

    private func message(_ text: String, isProblem: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: RiftDesign.Spacing.s) {
            if isProblem {
                Image(systemName: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .accessibilityHidden(true)
            }
            Text(text).lineLimit(4).help(text)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Wording

    private var outcome: UnansweredAlertOutcome { ConnectionAlertCountdown.outcome(for: prompt) }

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
        answer.developerExplanation(for: prompt)?.denyConsequences.first.map {
            String(localized: "The developer says: “\($0)”", comment: "What the app's developer says blocking breaks")
        }
    }

    // MARK: Answering

    /// Other waiting connections from the same app, which an Only This Time
    /// answer can cover too. A lasting rule needs no help: the filter checks
    /// every waiting connection again when the rules change.
    private var sameAppWaiting: [PromptRequest] {
        guard let application = prompt.application else { return [] }
        return others.filter { $0.application == application && $0.direction == prompt.direction }
    }

    private func decide(_ button: ConnectionAlertButton, fromKey: Bool) {
        answer.answer(button.action, to: prompt, sameApp: sameAppWaiting, fromKey: fromKey)
    }

    private func expire() async {
        isExpired = false
        await Task.sleep(until: prompt.answerDeadline)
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
        showsDetails = AlertFixture.opensDetails
        guard let action = AlertFixture.answer else { return }
        try? await Task.sleep(for: .seconds(1.5))
        answer.answer(action, to: prompt, sameApp: sameAppWaiting, fromKey: false)
    }
#endif
}

extension Task where Success == Never, Failure == Never {
    static func sleep(until date: Date) async {
        let wait = date.timeIntervalSinceNow
        if wait > 0 { try? await sleep(for: .seconds(wait)) }
    }
}
