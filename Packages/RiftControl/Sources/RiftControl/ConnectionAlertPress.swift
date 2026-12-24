import Foundation

/// When the latest run of clicks in an alert's window began. macOS counts a
/// click as part of a run, such as a double-click, when it follows the one
/// before within a time set in System Settings. That can be seconds.
public struct ConnectionAlertClickRun: Sendable, Equatable {
    /// Nil if no run began in this window. A second click can still arrive,
    /// when the first one was in a window that closed.
    public private(set) var began: Date?

    public init() {}

    public mutating func mouseDown(count: Int, at date: Date) {
        if count <= 1 { began = date }
    }
}

/// How Block or Allow was pressed.
public enum ConnectionAlertPress: Sendable, Equatable {
    case click(Date, runBegan: Date?)
    /// A key, or an assistive app such as VoiceOver.
    case other
    /// A key that's held down and repeats. It may have been pressed for
    /// something else, such as opening a minimized alert.
    case heldKey

    /// How long a new alert ignores clicks, which may be meant for what was
    /// there before.
    public static let clickDelay: TimeInterval = 0.5
    /// How long a new alert ignores a run of clicks that began before it. The
    /// second click of a double-click arrives within the interval set in System
    /// Settings, and someone who keeps clicking Block has to be able to block
    /// before time runs out.
    static func earlierRunDelay(doubleClickInterval: TimeInterval) -> TimeInterval {
        min(max(doubleClickInterval, 1), 5)
    }
    /// An event longer ago than this isn't what pressed the button.
    static let maximumEventAge: TimeInterval = 1

    /// VoiceOver presses a button without an event, so an old click or key can
    /// still be the latest one.
    /// - Parameters:
    ///   - clickedAt: the time of the app's latest event, or nil when that isn't
    ///     a click.
    ///   - keyRepeatedAt: the same for a key that repeats because it's held.
    public init(clickedAt: Date?, runBegan: Date?, keyRepeatedAt: Date? = nil, now: Date) {
        if let clickedAt, now.timeIntervalSince(clickedAt) < Self.maximumEventAge {
            self = .click(clickedAt, runBegan: runBegan)
        } else if let keyRepeatedAt, now.timeIntervalSince(keyRepeatedAt) < Self.maximumEventAge {
            self = .heldKey
        } else {
            self = .other
        }
    }

    /// Whether the press answers an alert that appeared at `presentedAt`.
    public func isAccepted(at now: Date, presentedAt: Date, doubleClickInterval: TimeInterval) -> Bool {
        switch self {
        case .click(let date, let runBegan):
            let beganHere = runBegan.map { $0 >= presentedAt } ?? false
            return date.timeIntervalSince(presentedAt) >= (beganHere ? Self.clickDelay : Self.earlierRunDelay(doubleClickInterval: doubleClickInterval))
        case .other:
            return ConnectionAlertKey.isAccepted(at: now, presentedAt: presentedAt)
        case .heldKey:
            return false
        }
    }
}
