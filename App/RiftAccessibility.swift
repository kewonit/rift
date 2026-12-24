import SwiftUI

extension View {
    /// Speaks a message with VoiceOver when it appears or changes, for text
    /// that shows up after an action and would otherwise go unheard.
    func riftAnnounces(_ message: String?) -> some View {
        onChange(of: message) { _, value in
            guard let value, !value.isEmpty else { return }
            AccessibilityNotification.Announcement(value).post()
        }
    }
}

/// Times in words for VoiceOver, where short labels such as "3m" or "12s"
/// would be read as letters.
enum RiftSpokenTime {
    /// "12 seconds", "1 minute, 5 seconds".
    static func duration(seconds: Int) -> String {
        Duration.seconds(max(0, seconds)).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .wide)
        )
    }
}
