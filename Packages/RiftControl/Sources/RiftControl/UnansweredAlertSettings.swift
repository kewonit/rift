import RiftCore
import RiftIPC
import Foundation

/// Settings › Alerts: how long an alert waits for an answer, and what happens
/// to the connection when there isn't one.
public struct UnansweredAlertSettings: Sendable, Hashable {
    public static let blocksKey = "alertsBlockUnanswered"
    public static let waitSecondsKey = "alertsAnswerWaitSeconds"
    public static let defaultWaitSeconds = 30
    /// The waits Settings offers. The longest is the filter's own cap.
    public static let waitChoices = [15, 30, 60, Int(UnansweredAlertPolicy.maximumWaitSeconds)]

    public let blocks: Bool
    public let waitSeconds: Int

    /// `storedWaitSeconds` is what Settings saved. Anything that isn't one of
    /// the choices, including the 0 of a setting never touched, is the
    /// default.
    public init(blocks: Bool, storedWaitSeconds: Int) {
        self.blocks = blocks
        self.waitSeconds = Self.waitChoices.contains(storedWaitSeconds)
            ? storedWaitSeconds : Self.defaultWaitSeconds
    }

    /// The policy the filter should hold. Nil for the defaults, so a policy
    /// that changes nothing keeps the bytes every filter accepts, and nil
    /// when the filter is too old to enforce one.
    public func filterPolicy(filterSupportsIt: Bool) -> UnansweredAlertPolicy? {
        guard filterSupportsIt, blocks || waitSeconds != Self.defaultWaitSeconds else { return nil }
        return try? UnansweredAlertPolicy(
            action: blocks ? .deny : .allow,
            waitSeconds: UInt16(waitSeconds)
        )
    }

    public static func waitTitle(_ seconds: Int) -> String {
        if seconds < 60 { return String(localized: "\(seconds) seconds", bundle: .module) }
        return String(localized: "\(seconds / 60) minutes", bundle: .module)
    }

    /// What Settings says under the choices.
    public func explanation(filterEnforces: Bool) -> String {
        guard blocks else {
            return String(localized: "If you don’t answer in time, Rift lets the connection through.", bundle: .module)
        }
        return filterEnforces
            ? String(localized: "If you don’t answer in time, the connection is blocked. That includes connections that would need an answer while Rift isn’t open. Before you log in, or while another account is using this Mac, they’re still allowed.", bundle: .module)
            : String(localized: "If you don’t answer in time, Rift blocks the connection. When Rift isn’t open, or before you log in, connections nobody can answer are still allowed.", bundle: .module)
    }
}

/// What happens to one waiting connection if nobody answers, and what makes
/// it happen.
public enum UnansweredAlertOutcome: Sendable, Equatable {
    case allowedByFilter
    case blockedByFilter
    /// The filter would allow the connection, because it's older than
    /// protocol 1.4 or hasn't taken the setting yet, so Rift answers Block
    /// just before the filter's deadline. This only works while Rift is open.
    case blockedByApp

    /// How long before the filter's deadline Rift answers Block.
    public static let appBlockLead: TimeInterval = 1.5

    public init(prompt: PromptRequest, blocksUnanswered: Bool) {
        if prompt.unansweredAction == .deny {
            self = .blockedByFilter
        } else {
            self = blocksUnanswered ? .blockedByApp : .allowedByFilter
        }
    }

    public var blocks: Bool { self != .allowedByFilter }

    /// The last moment an answer still counts.
    public func answerDeadline(for prompt: PromptRequest) -> Date {
        self == .blockedByApp
            ? prompt.deadline.addingTimeInterval(-Self.appBlockLead) : prompt.deadline
    }

    /// Whole seconds until the connection is allowed or blocked.
    public func secondsRemaining(for prompt: PromptRequest, now: Date) -> Int {
        max(0, Int(answerDeadline(for: prompt).timeIntervalSince(now).rounded(.up)))
    }

    /// "Blocks in 25 seconds". VoiceOver passes `spokenTime` for a time over a
    /// minute, which shows as "1:35".
    public func countdownLabel(remaining seconds: Int, spokenTime: String? = nil) -> String {
        switch seconds {
        case ...0:
            return blocks
                ? String(localized: "Time’s up. Blocked.", bundle: .module)
                : String(localized: "Time’s up. Allowed.", bundle: .module)
        case 1:
            return blocks
                ? String(localized: "Blocks in 1 second", bundle: .module)
                : String(localized: "Allows in 1 second", bundle: .module)
        case ..<60:
            return blocks
                ? String(localized: "Blocks in \(seconds) seconds", bundle: .module)
                : String(localized: "Allows in \(seconds) seconds", bundle: .module)
        default:
            let time = spokenTime ?? "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
            return blocks
                ? String(localized: "Blocks in \(time)", bundle: .module, comment: "A countdown in minutes and seconds")
                : String(localized: "Allows in \(time)", bundle: .module, comment: "A countdown in minutes and seconds")
        }
    }
}

/// Remembers what was going to happen to each waiting connection when Rift's
/// own time to block it ran out. A setting changed after that comes too late.
public struct UnansweredAlertDecisions: Sendable {
    private var made: [UUID: UnansweredAlertOutcome] = [:]

    public init() {}

    public func outcome(for prompt: PromptRequest, blocksUnanswered: Bool) -> UnansweredAlertOutcome {
        made[prompt.nonce] ?? UnansweredAlertOutcome(prompt: prompt, blocksUnanswered: blocksUnanswered)
    }

    /// Call this `appBlockLead` before the filter's deadline, then block the
    /// connection if the result is `blockedByApp`.
    public mutating func decide(_ prompt: PromptRequest, blocksUnanswered: Bool, now: Date) -> UnansweredAlertOutcome {
        // After sleep, this can come when the filter has already allowed it.
        let outcome = UnansweredAlertOutcome(prompt: prompt, blocksUnanswered: blocksUnanswered && now < prompt.deadline)
        made[prompt.nonce] = outcome
        return outcome
    }

    /// Rift's Block didn't reach the filter, which allows the connection.
    public mutating func blockFailed(_ prompt: PromptRequest) {
        made[prompt.nonce] = .allowedByFilter
    }

    public mutating func keepOnly(_ waiting: Set<UUID>) {
        made = made.filter { waiting.contains($0.key) }
    }
}
