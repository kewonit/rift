import RiftControl
import RiftCore
import RiftIPC
import SwiftUI

/// What VoiceOver hears from a connection alert. The alert counts down every
/// second on screen, but VoiceOver hears the time only when the alert opens
/// and once more when ten seconds are left.
@MainActor
enum ConnectionAlertSpeech {
    /// How long before the end VoiceOver says time is nearly up.
    static let finalWarning: TimeInterval = 10
    /// Alerts already announced, so the minimized one doesn't repeat one.
    private static var announced: Set<UUID> = []

    /// The countdown in words, such as "Allows in 25 seconds". It follows what
    /// happens to this connection if nobody answers, which the filter may
    /// decide itself.
    static func countdown(for prompt: PromptRequest, now: Date) -> String {
        let outcome = ConnectionAlertCountdown.outcome(for: prompt)
        let seconds = outcome.secondsRemaining(for: prompt, now: now)
        return outcome.countdownLabel(remaining: seconds, spokenTime: RiftSpokenTime.duration(seconds: seconds))
    }

    /// The question, then each warning, then how long is left, as one
    /// announcement so none of them cuts another off.
    static func opening(_ question: String, prompt: PromptRequest, now: Date = Date()) -> String {
        let warnings = ConnectionAlertWarnings.warnings(for: prompt).map { String(localized: "Warning: \($0.message)") }
        let time = countdown(for: prompt, now: now) + "."
        return ([question] + warnings + [time]).joined(separator: " ")
    }

    /// Announces an alert. With `onlyOnce`, an alert that was already
    /// announced, for example before it was minimized, stays quiet.
    static func announceOpening(_ question: String, prompt: PromptRequest, onlyOnce: Bool = false) {
        if onlyOnce, announced.contains(prompt.nonce) { return }
        if announced.count > 200 { announced.removeAll() }
        announced.insert(prompt.nonce)
        AccessibilityNotification.Announcement(opening(question, prompt: prompt)).post()
    }
}

/// Speaks an alert's last ten seconds once, and a problem that keeps the
/// alert open, such as an answer that couldn't be sent.
struct ConnectionAlertAnnouncements: ViewModifier {
    let prompt: PromptRequest
    /// While an answer is on its way, or once a rule is saved, the countdown
    /// no longer needs saying.
    var answered = false
    var problem: String?
    /// For the minimized alert, which otherwise appears without a word.
    var arrivalQuestion: String?

    private struct CountdownKey: Equatable {
        let nonce: UUID
        let answered: Bool
    }

    func body(content: Content) -> some View {
        content
            .task(id: prompt.nonce) {
                guard let arrivalQuestion, prompt.answerDeadline.timeIntervalSinceNow >= 5 else { return }
                ConnectionAlertSpeech.announceOpening(arrivalQuestion, prompt: prompt, onlyOnce: true)
            }
            .task(id: CountdownKey(nonce: prompt.nonce, answered: answered)) {
                guard !answered else { return }
                let wait = prompt.answerDeadline.timeIntervalSinceNow - ConnectionAlertSpeech.finalWarning
                // An alert that opens with little time left said so already.
                guard wait > 5 else { return }
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                AccessibilityNotification.Announcement(
                    ConnectionAlertSpeech.countdown(for: prompt, now: Date())
                ).post()
            }
            .riftAnnounces(problem)
    }
}
