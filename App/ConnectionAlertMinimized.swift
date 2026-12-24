import RiftControl
import RiftCore
import RiftIPC
import SwiftUI

/// The question and the countdown on one line, with a button that opens the
/// whole alert. The connection still waits while this shows.
struct ConnectionAlertMinimizedView: View {
    let prompt: PromptRequest
    let controller: ControlPlaneController
    let artworkStore: ApplicationArtworkStore
    let open: () -> Void
    @State private var artwork: ApplicationArtwork?

    var body: some View {
        HStack(spacing: RiftDesign.Spacing.m) {
            HStack(spacing: RiftDesign.Spacing.s) {
                ConnectionAlertIcon(
                    identity: prompt.application, artwork: artwork?.image, size: 24, warned: prompt.isWarned
                )
                Text(question(ConnectionAlertPresentation.server(for: prompt).map {
                    ServerName.shortened($0, maximumLength: 32)
                }))
                .accessibilityLabel(question(ConnectionAlertPresentation.server(for: prompt)))
                .help(ConnectionAlertPresentation.server(for: prompt) ?? "")
            }
            ConnectionAlertCountdownText(prompt: prompt)
            Button("Open", action: open)
                .keyboardShortcut(.defaultAction)
                .help("Return")
        }
        .lineLimit(1)
        .padding(RiftDesign.Spacing.m)
        .fixedSize()
        .accessibilityElement(children: .contain)
        // This can appear without the whole alert ever showing, so it says
        // what's waiting, and when ten seconds are left.
        .modifier(ConnectionAlertAnnouncements(
            prompt: prompt, arrivalQuestion: question(ConnectionAlertPresentation.server(for: prompt))
        ))
        .task(id: prompt.nonce) {
            // As in the full alert: if news that the filter resolved the
            // connection never arrives, clear it after the deadline.
            await Task.sleep(until: prompt.deadline.addingTimeInterval(2))
            guard !Task.isCancelled else { return }
            controller.removePendingPrompt(prompt.nonce)
        }
        .task(id: prompt.application) {
            artwork = nil
            guard let identity = prompt.application else { return }
            let found = await artworkStore.artwork(for: identity)
            if !Task.isCancelled { artwork = found }
        }
    }

    private func question(_ server: String?) -> String {
        ConnectionAlertPresentation.question(
            application: ConnectionAlertPresentation.applicationName(
                for: prompt, resolved: artwork?.displayName, maximumLength: 24
            ),
            server: server, direction: prompt.direction
        )
    }
}

@MainActor
enum ConnectionAlertCountdown {
    /// Settings › Alerts can block unanswered connections instead of allowing
    /// them. A filter that speaks protocol 1.4 does it itself. For an older
    /// one, Rift answers Block just before the filter's deadline.
    static let blocksUnansweredKey = UnansweredAlertSettings.blocksKey

    static var blocksUnanswered: Bool { UserDefaults.standard.bool(forKey: blocksUnansweredKey) }

    /// What happens to this connection if nobody answers.
    static func outcome(
        for prompt: PromptRequest, blocksUnanswered: Bool = blocksUnanswered
    ) -> UnansweredAlertOutcome {
        PromptPanelController.shared.decisions.outcome(for: prompt, blocksUnanswered: blocksUnanswered)
    }
}

/// "Allows in 25 seconds". Its value is read when someone moves to it, so
/// VoiceOver doesn't speak each second.
struct ConnectionAlertCountdownText: View {
    let prompt: PromptRequest

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            // Settings › Alerts can change the outcome while the alert is open,
            // until the moment Rift would block the connection itself.
            let outcome = ConnectionAlertCountdown.outcome(for: prompt)
            ZStack(alignment: .trailing) {
                // Keeps the same width while the time runs down.
                Text(outcome.countdownLabel(remaining: 59)).hidden()
                Text(outcome.countdownLabel(remaining: outcome.secondsRemaining(for: prompt, now: context.date)))
                    .accessibilityLabel("Time to answer")
                    .accessibilityValue(ConnectionAlertSpeech.countdown(for: prompt, now: context.date))
            }
        }
        .monospacedDigit()
        .fixedSize()
    }
}
