import Foundation
import RiftCore

/// The words for each mode. The names describe what happens to a connection
/// with no rule, so someone can predict a mode without learning its meaning.
/// `riftctl status` prints the name, so the words come from `RiftLocale.bundle`.
extension OperationMode {
    public static let choices: [OperationMode] = [.silentAllow, .alert, .silentDeny, .filterOff]

    public var displayName: String {
        switch self {
        case .alert: String(localized: "Ask Me", bundle: RiftLocale.bundle)
        case .silentAllow: String(localized: "Allow and Watch", bundle: RiftLocale.bundle)
        case .silentDeny: String(localized: "Block Unless Allowed", bundle: RiftLocale.bundle)
        case .filterOff: String(localized: "Pause Rules", bundle: RiftLocale.bundle)
        case .degradedFallback: String(localized: "Unknown", bundle: RiftLocale.bundle)
        }
    }

    public var summary: String {
        switch self {
        case .alert: String(localized: "Ask about new connections with no rule.", bundle: RiftLocale.bundle)
        case .silentAllow: String(localized: "Allow new connections unless a rule blocks them.", bundle: RiftLocale.bundle)
        case .silentDeny: String(localized: "Block new connections unless a rule allows them.", bundle: RiftLocale.bundle)
        case .filterOff: String(localized: "Allow everything and turn your rules off.", bundle: RiftLocale.bundle)
        case .degradedFallback: String(localized: "Rift can’t confirm how connections are handled.", bundle: RiftLocale.bundle)
        }
    }

    public var needsConfirmation: Bool { self == .silentDeny || self == .filterOff }

    public var confirmationTitle: String {
        self == .filterOff ? String(localized: "Pause your rules?", bundle: RiftLocale.bundle) : String(localized: "Block everything without an Allow rule?", bundle: RiftLocale.bundle)
    }

    public var confirmationMessage: String {
        self == .filterOff
            ? String(localized: "All connections are allowed until you resume your rules. Rift still shows connections.", bundle: RiftLocale.bundle)
            : String(localized: "Apps without an Allow rule lose network access. Rift filters only TCP and UDP, so other traffic, such as ping, isn’t blocked.", bundle: RiftLocale.bundle)
    }

    /// Whether quitting needs a confirmation. With rules paused and nothing
    /// waiting for an answer, quitting changes nothing.
    public func quitNeedsConfirmation(waitingConnections: Int) -> Bool {
        self != .filterOff || waitingConnections > 0
    }

    /// What happens to connections while Rift isn't running. The filter keeps
    /// working, but it can't ask anyone.
    public var quitMessage: String {
        switch self {
        case .alert:
            String(localized: "Your rules stay in effect, but Rift can’t ask while it’s closed. Connections with no rule are allowed until you open it again.", bundle: RiftLocale.bundle)
        case .silentDeny:
            String(localized: "Your rules stay in effect, and connections with no rule stay blocked. Connection history may have gaps.", bundle: RiftLocale.bundle)
        case .filterOff:
            String(localized: "Your rules stay paused, and all connections stay allowed.", bundle: RiftLocale.bundle)
        case .silentAllow, .degradedFallback:
            String(localized: "Your rules stay in effect, and connections with no rule stay allowed. Connection history may have gaps.", bundle: RiftLocale.bundle)
        }
    }

    /// The same, for someone who chose to block what they don't answer.
    /// - Parameter blocksUnanswered: whether the filter does that by itself.
    public func quitMessage(blocksUnanswered: Bool) -> String {
        guard self == .alert, blocksUnanswered else { return quitMessage }
        return String(localized: "Your rules stay in effect, but Rift can’t ask while it’s closed. Connections with no rule are blocked until you open it again.", bundle: RiftLocale.bundle)
    }
}
